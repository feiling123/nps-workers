import AppKit
import CryptoKit
import Darwin
import SwiftUI

/// R12I：详情区标签（设备 / 本机代理）。
enum AdminDetailTab: String, CaseIterable, Identifiable {
    case device = "设备"
    case proxy = "本机代理"
    var id: String { rawValue }
}

@MainActor
final class AdminWindow: NSObject, ObservableObject, NSWindowDelegate {
    @Published var token = ""
    @Published var query = ""
    @Published var draftName = ""
    /// R12H：侧栏选中设备（按 record_id）；断开时清空。
    @Published var selection: String?
    /// R12I：详情区标签（设备 / 本机代理）。
    @Published var detailTab: AdminDetailTab = .device
    /// R12J补：钥匙串写入后触发视图刷新（keyStore 本身不可观察）。
    @Published private(set) var keyStoreRevision = 0
    /// R12M：轮换后待自动启动的本机代理（record_id → 端口）。
    @Published var pendingAutoStart: [String: UInt16] = [:]
    /// R12M：代理页未建条目时的端口草稿（留空默认 1080）。
    @Published var draftPort = ""
    /// R12N：未建条目时的代理认证草稿（首次启动时带入条目）。
    @Published var draftUser = ""
    @Published var draftPass = ""
    /// R12J：设备密钥存取（演示/自检路径为内存版，不触真实钥匙串）。
    private let injectedStore: DeviceKeyStoring?
    var keyStore: DeviceKeyStoring {
        injectedStore ?? KeychainDeviceKeyStore(service: preferences.deviceKeyService)
    }
    @Published private(set) var rows: [AdminSnapshot.Device] = []
    @Published private(set) var status = "未连接"
    @Published private(set) var connected = false
    @Published private(set) var busy = false
    /// R12N：后台刷新进行中（不阻断 UI，仅防重叠请求）。
    @Published private(set) var fetching = false
    @Published private(set) var issued: AdminClient.Issued?
    @Published private(set) var showingHistory = false
    @Published private(set) var events: [AdminAudit.Event] = []
    @Published private(set) var notice = ""
    private var dialogOpen = false
    private var job: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var window: NSWindow?
    private var client: AdminClient?
    let demo: Bool
    let preferences: AppSettings
    @Published var showingSettings = false
    @Published private(set) var connecting = false
    var configured: Bool { client != nil }

    private static func makeClient(_ location: WorkerLocation) -> AdminClient {
        AdminClient(scheme: location.tls ? "https" : "http", host: location.host,
                    port: location.port, path: location.adminPath)
    }

    func restoreLogin() {
        guard !demo, configured, preferences.automatic, !connected, !connecting else { return }
        guard let saved = preferences.savedToken() else {
            status = "无法读取已保存的密钥，请在设置中重新填写。"
            return
        }
        token = saved
        connect()
    }

    func savePreferences(location next: WorkerLocation?, theme: AppTheme,
                         automatic: Bool, token: String) throws {
        let changed = next != preferences.location
        let needsLogin = changed || !token.isEmpty
        if needsLogin && (busy || dialogOpen || issued != nil) {
            throw PreferenceError("请先完成当前设备操作，再更改连接设置。")
        }
        if changed && ProxyList.shared.items.contains(where: { $0.busy }) {
            throw PreferenceError("请先停止正在使用的代理，再切换服务地址或路径。")
        }
        try preferences.save(location: next, theme: theme, automatic: automatic, token: token)
        theme.apply()
        if needsLogin {
            disconnect()
            if changed {
                ProxyList.shared.close()
                client = next.map(Self.makeClient)
            }
            restoreLogin()
        }
    }

    /// R12I：当前选中设备（按 record_id）。
    var selectedDevice: AdminSnapshot.Device? {
        guard let selection else { return nil }
        return rows.first { $0.record_id == selection }
    }

    /// R12I：点击侧栏行：选中并重置名称草稿（详情默认展示完整信息）。
    /// R12J：代理页打开时按选中设备自动从钥匙串填充代理密钥（可手动覆盖）。
    func select(_ recordID: String) {
        selection = recordID
        draftName = rows.first { $0.record_id == recordID }?.name ?? ""
        fillProxyKeyFromStore(recordID: recordID)
    }

    /// R12J：切换详情标签；切到代理页时按选中设备自动填充。
    func switchDetailTab(_ tab: AdminDetailTab) {
        detailTab = tab
        if let record = selection { fillProxyKeyFromStore(recordID: record) }
    }

    private func fillProxyKeyFromStore(recordID: String) {
        guard detailTab == .proxy, let item = ProxyList.shared.selected,
              item.keyHex.isEmpty, let key = keyStore.load(record: recordID) else { return }
        item.keyHex = key
    }

    /// R12J补：钥匙串写入后触发视图刷新并尝试回填。
    func bumpKeyStore() {
        keyStoreRevision &+= 1
        if let record = selection { fillProxyKeyFromStore(recordID: record) }
    }

    /// R12M：轮换密钥并自动启动本机代理（旧设备钥匙串无密时的一键路径）。
    /// 轮换会断开当前 npc 连接并作废旧密钥，需用新密钥重编 npc。
    func rotateAndStartProxy(_ device: AdminSnapshot.Device, port: UInt16) {
        guard let client else { return }
        guard connected && !busy && !dialogOpen && !showingHistory else { return }
        dialogOpen = true
        defer { dialogOpen = false }
        let prompt = NSAlert()
        prompt.alertStyle = .warning
        prompt.messageText = "轮换密钥并启动代理 · \(device.name)"
        prompt.informativeText = "将签发新设备密钥（自动存入钥匙串并启动本机代理），旧密钥立即失效——设备上的 npc 需用新密钥重新编译部署。新密钥不会显示。"
        prompt.addButton(withTitle: "取消")
        prompt.addButton(withTitle: "轮换并启动")
        guard prompt.runModal() == .alertSecondButtonReturn else { return }
        pendingAutoStart[device.record_id] = port
        perform { [self] in
            return try await client.issue(token, replacing: device)
        }
    }

    /// R12M：为设备创建/复用共享代理条目并启动（密钥来自轮换结果）。
    private func startProxyForDevice(record: String, key: String, port: UInt16) {
        let list = ProxyList.shared
        let item: ProxyController
        if let existing = list.items.first(where: { $0.keyHex == key }) {
            item = existing
        } else {
            list.add()
            guard let added = list.items.last else { return }
            item = added
            // R12N：新建条目带入首启前配置的认证草稿。
            item.username = draftUser
            item.password = draftPass
        }
        item.keyHex = key
        item.portText = String(port)
        list.start(item)
    }

    init(localPort: UInt16? = nil, adminPath: String = "/admin",
         keyStore: DeviceKeyStoring? = nil, preferences: AppSettings? = nil) {
        let settings = preferences ?? AppSettings.shared
        self.preferences = settings
        demo = localPort != nil
        if let localPort {
            var normalized = adminPath
            while normalized.count > 1 && normalized.hasSuffix("/") { normalized.removeLast() }
            client = AdminClient(scheme: "http", host: "127.0.0.1", port: localPort, path: normalized)
        } else {
            client = settings.location.map(Self.makeClient)
        }
        // R12J：--local-admin（演示/自检）用内存存取，避免污染真实钥匙串。
        injectedStore = keyStore ?? (localPort != nil ? MemoryDeviceKeyStore() : nil)
        super.init()
    }

    func show(testing: Bool = false) {
        if window == nil {
            let panel = NSWindow(contentViewController: NSHostingController(rootView: AdminView(model: self)))
            panel.title = "NPS 管理"
            panel.setContentSize(NSSize(width: 1000, height: 640))
            panel.styleMask.insert(.resizable)
            panel.styleMask.insert(.miniaturizable)
            panel.isReleasedWhenClosed = false
            panel.isRestorable = false
            panel.delegate = self
            panel.center()
            window = panel
        }
        if testing { window?.contentView?.layoutSubtreeIfNeeded() }
        else { window?.makeKeyAndOrderFront(nil) }
    }

    func windowWillClose(_ notification: Notification) { disconnect() }

    func startDemo(key: String, testing: Bool) {
        guard demo, let client else { return }
        token = key
        show(testing: testing)
        connect()
        if testing {
            Task {
                await job?.value
                window?.contentView?.layoutSubtreeIfNeeded()
                guard rows.count == 1, let original = rows.first,
                      original.name == "演示设备", !original.online else { exit(2) }
                // This flow only runs against the disposable loopback demo.
                let peer = client.duplicated()
                do { try await peer.update(key, device: original, name: "另一端保存") }
                catch { exit(2) }
                perform {
                    try await client.update(key, device: original, name: "过期编辑")
                    return nil
                }
                await job?.value
                guard rows.first?.name == "另一端保存", rows.first?.revision == 2,
                      !notice.isEmpty else { exit(2) }
                dismissNotice()
                toggleHistory()
                refresh() // A second click while busy must not start another request.
                await job?.value
                window?.contentView?.layoutSubtreeIfNeeded()
                guard showingHistory, events.count == 3, events.first?.result == "stale" else { exit(2) }
                toggleHistory()
                let pending = job
                try? await Task.sleep(nanoseconds: 50_000_000)
                disconnect()
                await pending?.value
                guard token.isEmpty && rows.isEmpty && events.isEmpty && !connected && !busy else { exit(2) }
                do {
                    try await Self.runPresentationChecks()
                } catch {
                    print("FAIL: admin window presentation scenarios could not run")
                    exit(2)
                }
                print("PASS: admin window conflict recovery, audit, duplicate refresh and disconnect during request")
                print("PASS: admin window 401/403 denial and 409 limit/revoked notices")
                exit(0)
            }
        } else { NSApp.activate(ignoringOtherApps: true) }
    }

    func disconnect() {
        timer?.cancel()
        timer = nil
        job?.cancel()
        job = nil
        connecting = false
        fetching = false
        draftPort = ""
        draftUser = ""
        draftPass = ""
        pendingAutoStart.removeAll()
        token = ""
        query = ""
        selection = nil
        draftName = ""
        rows = []
        showingHistory = false
        events = []
        notice = ""
        issued = nil
        status = "未连接"
        busy = false
        connected = false
    }

    func dismissKey() { issued = nil; refresh() }
    func dismissNotice() { notice = "" }

    func toggleHistory() {
        guard connected && !busy && issued == nil else { return }
        showingHistory.toggle()
        events = []
        rows = []
        status = "正在读取…"
        refresh()
    }

    func connect() {
        guard let client, !busy, !connected, !connecting else { return }
        connecting = true
        status = "正在验证管理连接…"
        job = Task {
            do {
                let snapshot = try await client.list(token)
                try Task.checkCancellation()
                rows = snapshot.devices
                connected = true
                connecting = false
                status = "在线 \(rows.filter(\.online).count) / \(rows.count) 台 · 每 5 秒刷新"
                scheduleRefresh()
            } catch {
                guard !Task.isCancelled else { return }
                connecting = false
                token = ""
                switch error {
                case AdminClient.Failure.unauthorized: status = "无权限，请检查管理员密钥"
                case AdminClient.Failure.missing: status = "管理接口不存在，请在设置中核对路径。"
                default: status = "连接失败，请检查网络与服务设置。"
                }
            }
        }
    }

    private func scheduleRefresh() {
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                self?.refresh()
            }
        }
    }

    func refresh() {
        guard !dialogOpen else { return }
        perform(writing: false, quiet: true) { nil }
    }

    /// quiet：后台/定时刷新不置 busy（避免每 5 秒全局按钮闪烁与旋转指示）。
    /// 串行保护用独立 fetching 标志：不阻断 UI，仅防重叠请求；写操作
    /// 仍可立即发起（并发 HTTP 互不影响，冲突由 If-Match 保护）。
    private func perform(writing: Bool = true, quiet: Bool = false,
                         _ change: @escaping @MainActor () async throws -> AdminClient.Issued?) {
        guard let client, connected && !busy && issued == nil, quiet ? !fetching : true else { return }
        if !quiet { job?.cancel() }
        fetching = true
        if !quiet { busy = true }
        if writing { notice = "" }
        job = Task {
            defer { if !Task.isCancelled { busy = false; fetching = false } }
            var committed = false
            do {
                try Task.checkCancellation()
                if showingHistory {
                    let audit = try await client.history(token)
                    try Task.checkCancellation()
                    events = audit.events
                    status = "最近 30 天 · 最多 50 条 · UTC 时间"
                    return
                }
                do {
                    let key = try await change()
                    try Task.checkCancellation()
                    issued = key
                    committed = writing
                    // R12J：签发/轮换成功即把 64hex 密钥存入钥匙串（账户 = record_id）。
                    if let key { keyStore.save(key: key.key, record: key.record_id) }
                    // R12M：轮换后自动启动挂起的本机代理（用户全程不接触密钥字符串）。
                    if let key, let port = pendingAutoStart[key.record_id] {
                        pendingAutoStart[key.record_id] = nil
                        startProxyForDevice(record: key.record_id, key: key.key, port: port)
                    }
                } catch AdminClient.Failure.stale {
                    try Task.checkCancellation()
                    notice = "设备已被另一端修改。本次更改未保存，请核对最新版本再操作。"
                } catch AdminClient.Failure.missing where writing {
                    try Task.checkCancellation()
                    notice = "原设备已删除或更换密钥，请核对最新列表。"
                }
                let snapshot = try await client.list(token)
                try Task.checkCancellation()
                rows = snapshot.devices
                // R12I：按 record_id 对齐的无感刷新——保留选中；选中失效时改选首台。
                if let selection, !rows.contains(where: { $0.record_id == selection }) {
                    self.selection = rows.first?.record_id
                }
                // 草稿保护：仅在草稿为空或与当前名称一致时同步，编辑中不覆盖。
                if let device = selectedDevice, draftName.isEmpty || draftName == device.name {
                    draftName = device.name
                }
                status = "在线 \(rows.filter(\.online).count) / \(rows.count) 台 · 每 5 秒刷新"
            } catch {
                if Task.isCancelled { return }
                rows = []
                events = []
                if committed { notice = "操作已保存，暂时无法读取最新列表。" }
                switch error {
                case AdminClient.Failure.unauthorized:
                    disconnect()
                    status = "无权限，请检查管理员密钥"
                case AdminClient.Failure.missing: status = "管理接口或设备不存在"
                case AdminClient.Failure.conflict: status = "设备达到上限或状态已变化"
                case AdminClient.Failure.invalid: status = "名称或响应无效，请刷新核对"
                default:
                    if writing && notice.isEmpty {
                        notice = "未确认操作结果，请先查看操作记录。若密钥已签发但未收到，请核对设备后再次轮换。"
                    }
                    status = showingHistory ? "操作记录暂不可用" : "无法确认设备状态，请刷新核对"
                }
            }
        }
    }

    func edit(_ device: AdminSnapshot.Device? = nil) {
        guard let client else { return }
        guard connected && !busy && !dialogOpen && !showingHistory else { return }
        dialogOpen = true
        defer { dialogOpen = false }
        let prompt = NSAlert()
        prompt.messageText = device == nil ? "新建设备" : "修改设备名称"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
        field.placeholderString = "设备名称（最多 64 个字符）"
        field.stringValue = device?.name ?? ""
        prompt.accessoryView = field
        prompt.addButton(withTitle: "保存")
        prompt.addButton(withTitle: "取消")
        prompt.window.initialFirstResponder = field
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...64).contains(name.unicodeScalars.count) else { status = "请填写 1 至 64 个字符的名称"; return }
        perform { [self] in
            if let device {
                try await client.update(token, device: device, name: name)
                return nil
            }
            return try await client.issue(token, name: name)
        }
    }

    /// R12H：详情卡片内联改名：校验名称后复用 perform（冲突/If-Match 提示不变）。
    func rename(_ device: AdminSnapshot.Device, to raw: String) {
        guard let client else { return }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard connected && !busy && !dialogOpen && !showingHistory else { return }
        guard (1...64).contains(name.unicodeScalars.count) else { status = "请填写 1 至 64 个字符的名称"; return }
        perform { [self] in
            try await client.update(token, device: device, name: name)
            return nil
        }
    }

    func confirm(_ device: AdminSnapshot.Device, remove: Bool) {
        guard let client else { return }
        guard connected && !busy && !dialogOpen && !showingHistory else { return }
        dialogOpen = true
        defer { dialogOpen = false }
        let prompt = NSAlert()
        let title = remove ? "删除设备" : "轮换密钥"
        prompt.alertStyle = .warning
        prompt.messageText = "\(title) · \(device.name)"
        prompt.informativeText = "当前连接将断开，原密钥立即失效。" + (remove ? "删除后无法恢复。" : "新密钥仅显示一次。")
        prompt.addButton(withTitle: "取消")
        prompt.addButton(withTitle: title)
        guard prompt.runModal() == .alertSecondButtonReturn else { return }
        if remove { removeDevice(device); return }
        perform { [self] in
            return try await client.issue(token, replacing: device)
        }
    }

    /// R12J：删除设备：成功后同步清除钥匙串中的设备密钥条目。
    func removeDevice(_ device: AdminSnapshot.Device) {
        guard let client else { return }
        perform { [self] in
            try await client.remove(token, device: device)
            try Task.checkCancellation()
            keyStore.delete(record: device.record_id)
            return nil
        }
    }

    /// --window-test 补充场景（R12E）：本地 HTTP 桩驱动 401/403 连接拒绝与 409 冲突提示，
    /// 断言用户可见文案；仅回环、合成数据，不新增错误类别，也不触任何真实网络。
    private static func runPresentationChecks() async throws {
        let token = String(repeating: "k", count: 48)
        // 连接（⌘D 未连接态）时密钥错误：401 与 403 都应回到未连接并提示检查管理员密钥。
        for code in [401, 403] {
            let stub = try AdminHttpStub { (_: String, _: String) -> (Int, String) in (code, "") }
            let window = AdminWindow(localPort: stub.port)
            window.token = token
            window.connect()
            await window.job?.value
            guard !window.connected, window.status.contains("密钥") else {
                print("FAIL: connect \(code) should return to disconnected with key notice")
                exit(2)
            }
            window.disconnect()
            stub.stop()
        }
        let empty = "{\"now_ms\":1000,\"devices\":[]}"
        do {
            // 新建设备：服务端 409 limit_reached，提示须含「上限」。
            let stub = try AdminHttpStub { (method: String, path: String) -> (Int, String) in
                if method == "GET", path == "/admin/devices" { return (200, empty) }
                return (409, "")
            }
            let window = AdminWindow(localPort: stub.port)
            window.token = token
            window.connect()
            await window.job?.value
            guard window.connected else { print("FAIL: stub list should connect"); exit(2) }
            guard let client = window.client else { exit(2) }
            window.perform { try await client.issue(window.token, name: "超限设备") }
            await window.job?.value
            guard window.status.contains("上限") else { print("FAIL: 409 limit should mention cap"); exit(2) }
            window.disconnect()
            stub.stop()
        }
        do {
            // 对已撤销设备改名：服务端 409 revoked，提示须含「撤销」或「状态」。
            let stub = try AdminHttpStub { (method: String, _: String) -> (Int, String) in
                if method == "GET" { return (200, empty) }
                return (409, "")
            }
            let window = AdminWindow(localPort: stub.port)
            window.token = token
            window.connect()
            await window.job?.value
            let revoked = AdminSnapshot.Device(
                record_id: String(repeating: "1", count: 32),
                device_id: String(repeating: "a", count: 32),
                name: "已撤销", created_ms: 100, revision: 1, revoked: true,
                online: false, last_seen_ms: 100,
                sides: AdminSnapshot.Sides(npc: false, mac: false))
            guard let client = window.client else { exit(2) }
            window.perform { try await client.update(window.token, device: revoked, name: "改名"); return nil }
            await window.job?.value
            guard window.status.contains("撤销") || window.status.contains("状态") else {
                print("FAIL: 409 revoked should mention revoked or state")
                exit(2)
            }
            window.disconnect()
            stub.stop()
        }
        do {
            // R12J：签发后密钥入库存取、删除设备后清除（演示路径为内存存取）。
            let key = String(repeating: "0f", count: 32)
            let digest = Data(SHA256.hash(data: Data((0..<32).map { _ in UInt8(0x0f) })))
            let device = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
            let record = String(repeating: "3", count: 32)
            let issuedJSON = #"{"key":"\#(key)","device_id":"\#(device)","record_id":"\#(record)"}"#
            let stub = try AdminHttpStub { (method: String, path: String) -> (Int, String) in
                if method == "GET", path == "/admin/devices" { return (200, empty) }
                if method == "POST", path == "/admin/devices" { return (201, issuedJSON) }
                if method == "DELETE" { return (204, "") }
                return (404, "")
            }
            let window = AdminWindow(localPort: stub.port)
            window.token = token
            window.connect()
            await window.job?.value
            guard let client = window.client else { exit(2) }
            window.perform { try await client.issue(window.token, name: "钥匙串设备") }
            await window.job?.value
            guard window.keyStore.load(record: record) == key else {
                print("FAIL: issued key should be stored")
                exit(2)
            }
            window.dismissKey()
            await window.job?.value
            window.removeDevice(AdminSnapshot.Device(
                record_id: record, device_id: device, name: "钥匙串设备", created_ms: 100,
                revision: 1, revoked: false, online: false, last_seen_ms: 0,
                sides: AdminSnapshot.Sides(npc: false, mac: false)))
            await window.job?.value
            guard window.keyStore.load(record: record) == nil else {
                print("FAIL: removed device should clear stored key")
                exit(2)
            }
            window.disconnect()
            stub.stop()
        }
    }

    /// 仅供冒烟与测试：等待当前请求完成（无请求时立即返回）。
    func waitForIdle() async {
        await job?.value
    }

    /// R12K 冒烟：密钥存取语义检查（内存实现，不触真实钥匙串）。
    static func smokeKeyStoreCheck() {
        let store = MemoryDeviceKeyStore()
        let key = String(repeating: "0f", count: 32)
        _ = store.save(key: key, record: "record-a")
        _ = store.save(key: "ff", record: "record-b")
        guard store.load(record: "record-a") == key,
              store.load(record: "record-b") == "ff",
              store.load(record: "missing") == nil else {
            print("FAIL: key store save and load")
            exit(1)
        }
        _ = store.save(key: "aa", record: "record-a")
        guard store.load(record: "record-a") == "aa" else {
            print("FAIL: key store overwrite")
            exit(1)
        }
        store.delete(record: "record-a")
        guard store.load(record: "record-a") == nil else {
            print("FAIL: key store delete")
            exit(1)
        }
        print("PASS: key store save, overwrite and delete")
    }

    /// R12H/R12I 冒烟：空列表 → 连接面板 → 合成桩连接 → 列表渲染 →
    /// 二次响应后选中保持与草稿保护 → 断开。复用 AdminHttpStub（仅回环合成数据）。
    static func smokeStubConnection() async {
        final class Phase {
            private let lock = NSLock()
            private var count = 0
            func next() -> Int {
                lock.lock(); defer { lock.unlock() }
                count += 1
                return count
            }
        }
        let oneV1 = #"{"record_id":"11111111111111111111111111111111","device_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","name":"冒烟设备一","created_ms":500,"revision":1,"revoked":false,"online":true,"last_seen_ms":800,"sides":{"npc":true,"mac":false}}"#
        let oneV2 = #"{"record_id":"11111111111111111111111111111111","device_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","name":"冒烟设备一改","created_ms":500,"revision":2,"revoked":false,"online":true,"last_seen_ms":900,"sides":{"npc":true,"mac":false}}"#
        let two = #"{"record_id":"22222222222222222222222222222222","device_id":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","name":"冒烟设备二","created_ms":400,"revision":1,"revoked":true,"online":false,"last_seen_ms":0,"sides":{"npc":false,"mac":false}}"#
        let listOne = #"{"now_ms":1000,"devices":["# + oneV1 + "," + two + "]}"
        let listTwo = #"{"now_ms":2000,"devices":["# + oneV2 + "," + two + "]}"
        do {
            let phase = Phase()
            let stub = try AdminHttpStub { (method: String, path: String) -> (Int, String) in
                if method == "GET", path == "/admin/devices" {
                    return (200, phase.next() == 1 ? listOne : listTwo)
                }
                return (404, "")
            }
            let window = AdminWindow(localPort: stub.port)
            window.token = String(repeating: "s", count: 48)
            window.connect()
            await window.waitForIdle()
            guard window.connected, window.rows.count == 2,
                  window.rows.first?.name == "冒烟设备一" else {
                print("FAIL: management window synthetic list rendering")
                exit(1)
            }
            // R12I：二次响应后选中保持、草稿不被覆盖。
            let first = window.rows[0].record_id
            window.select(first)
            window.draftName = "未保存草稿"
            window.refresh()
            await window.waitForIdle()
            guard window.rows.first?.revision == 2, window.selection == first,
                  window.draftName == "未保存草稿" else {
                print("FAIL: refresh must keep selection and protect draft")
                exit(1)
            }
            // 草稿为空时同步到最新名称。
            window.draftName = ""
            window.refresh()
            await window.waitForIdle()
            guard window.draftName == "冒烟设备一改" else {
                print("FAIL: empty draft should sync to latest name")
                exit(1)
            }
            window.disconnect()
            stub.stop()
            let suite = "nps.smoke." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let vault = MemoryDeviceKeyStore()
            let owner = try AdminHttpStub { method, path in
                method == "GET" && path == "/owner/devices" ? (200, listOne) : (401, "")
            }
            defer { owner.stop() }
            let address = "http://127.0.0.1:\(owner.port)"
            let location = try WorkerLocation(address: address, admin: "/owner", relay: "/tunnel")
            let settings = AppSettings(defaults: defaults, vault: vault)
            try settings.save(location: location, theme: .dark, automatic: true,
                              token: String(repeating: "s", count: 48))
            let restored = AdminWindow(keyStore: MemoryDeviceKeyStore(),
                                       preferences: AppSettings(defaults: defaults, vault: vault))
            restored.restoreLogin()
            await restored.waitForIdle()
            guard restored.connected, restored.rows.count == 2, ProxyList.shared.items.isEmpty else {
                print("FAIL: saved login should restore management only")
                exit(1)
            }
            restored.disconnect()
            try restored.savePreferences(location: location, theme: .light, automatic: true, token: "")
            guard !restored.connected && !restored.connecting else { exit(1) }
            let rejected = try WorkerLocation(address: address, admin: "/denied", relay: "/tunnel")
            try restored.savePreferences(location: rejected, theme: .system, automatic: true,
                                         token: String(repeating: "x", count: 48))
            await restored.waitForIdle()
            guard !restored.connected, restored.token.isEmpty, restored.status.contains("密钥") else { exit(1) }
            print("PASS: custom management path, login restoration, theme change and failed login")
            print("PASS: management window connects to stub and renders list")
            print("PASS: refresh keeps selection, protects draft and updates rows")
        } catch {
            print("FAIL: management smoke stub could not start")
            exit(1)
        }
    }
}

/// --window-test 场景专用本地 HTTP 桩：仅监听 127.0.0.1，按方法与路径返回预设
/// 状态码与固定 JSON；不解析业务、不落盘、不访问真实网络。
private final class AdminHttpStub {
    private let fd: Int32
    private let lock = NSLock()
    private var closed = false
    let port: UInt16

    init(respond: @escaping (_ method: String, _ path: String) -> (Int, String)) throws {
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { throw CocoaError(.fileReadUnknown) }
        fd = sock
        var reuse: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(sock, 8) == 0 else { Darwin.close(sock); throw CocoaError(.fileReadUnknown) }
        var local = sockaddr_in()
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &local) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(sock, $0, &size) }
        }
        guard named == 0 else { Darwin.close(sock); throw CocoaError(.fileReadUnknown) }
        port = UInt16(bigEndian: local.sin_port)
        DispatchQueue.global().async { [weak self] in
            guard let self else { return }
            while true {
                let client = accept(self.fd, nil, nil)
                guard client >= 0 else { return }
                self.serve(client, respond)
            }
        }
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        if !closed {
            closed = true
            Darwin.close(fd)
        }
    }

    private func serve(_ client: Int32, _ respond: (_ method: String, _ path: String) -> (Int, String)) {
        defer { Darwin.close(client) }
        var received = [UInt8]()
        var chunk = [UInt8](repeating: 0, count: 8192)
        var headEnd = -1
        while headEnd < 0 {
            let count = recv(client, &chunk, chunk.count, 0)
            guard count > 0 else { return }
            received.append(contentsOf: chunk[0..<count])
            headEnd = Self.headerEnd(of: received) ?? -1
        }
        let head = String(decoding: received[0..<headEnd], as: UTF8.self)
        let lines = head.split(separator: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ")
        guard parts.count >= 2 else { return }
        var length = 0
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1)
            if pair.count == 2, pair[0].lowercased() == "content-length" {
                length = Int(pair[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        while received.count < headEnd + 4 + length {
            let count = recv(client, &chunk, chunk.count, 0)
            guard count > 0 else { break }
            received.append(contentsOf: chunk[0..<count])
        }
        let (status, body) = respond(String(parts[0]), String(parts[1]))
        let reasons = [200: "OK", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 409: "Conflict"]
        let reply = "HTTP/1.1 \(status) \(reasons[status] ?? "Error")\r\ncontent-type: application/json\r\n"
            + "content-length: \(body.utf8.count)\r\nconnection: close\r\n\r\n" + body
        let bytes = [UInt8](reply.utf8)
        var sent = 0
        while sent < bytes.count {
            let size = bytes.withUnsafeBufferPointer {
                Darwin.send(client, $0.baseAddress! + sent, bytes.count - sent, 0)
            }
            guard size > 0 else { return }
            sent += size
        }
    }

    private static func headerEnd(of bytes: [UInt8]) -> Int? {
        guard bytes.count >= 4 else { return nil }
        for index in 0...bytes.count - 4 where bytes[index] == 13 && bytes[index + 1] == 10
            && bytes[index + 2] == 13 && bytes[index + 3] == 10 {
            return index
        }
        return nil
    }
}

/// R12H：主窗口视图——ChatGPT 风格三区布局（顶栏 + 侧栏 + 详情），全部系统
/// 控件与系统色，深浅模式自动跟随；未连接时居中显示连接面板。
private struct AdminView: View {
    @ObservedObject var model: AdminWindow

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            if !model.notice.isEmpty { noticeBanner }
            if model.connected {
                HStack(spacing: 0) {
                    sidebar
                    Divider()
                    detail
                }
            } else {
                connectPanel
            }
        }
        .sheet(isPresented: $model.showingSettings) { SettingsWindow(model: model) }
        .frame(minWidth: 880, minHeight: 560)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: 顶栏

    private var topBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Circle()
                    .fill(model.connected ? Color.accentColor : Color(nsColor: .systemGray))
                    .frame(width: 8, height: 8)
                Text(model.connected ? "已连接" : model.connecting ? "连接中" : "未连接")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(model.connected ? Color.primary : Color.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(Color(nsColor: .controlBackgroundColor)))
            Spacer()
            if model.busy || model.connecting { ProgressView().controlSize(.small) }
            if !model.demo {
                Button { model.showingSettings = true } label: {
                    Label("设置", systemImage: "gearshape")
                }
                .help("设置 (⌘,)")
            }
            if model.connected {
                if model.issued == nil {
                    Button(model.showingHistory ? "返回设备" : "操作记录") { model.toggleHistory() }
                        .disabled(model.busy)
                }
                Button("刷新") { model.refresh() }
                    .disabled(model.busy || model.issued != nil)
                if !model.demo {
                    Button("断开") { model.disconnect() }
                        .disabled(model.busy || model.issued != nil)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var noticeBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(model.notice).font(.footnote).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("知道了") { model.dismissNotice() }.controlSize(.small)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .padding(.horizontal, 16).padding(.top, 8)
    }

    // MARK: 未连接：居中连接面板

    private var connectPanel: some View {
        VStack(spacing: 18) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 64))
                .foregroundStyle(.secondary)
            Text(model.demo ? "本地演示" : model.configured ? "连接到管理端" : "设置管理连接")
                .font(.title2)
            if !model.configured {
                Text("首次使用请先设置 Worker 地址和管理员密钥。")
                    .foregroundStyle(.secondary)
                Button("打开设置…") { model.showingSettings = true }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            } else if model.connecting {
                Button("取消连接") { model.disconnect() }
            } else {
                if model.demo {
                    Text("演示密钥已由启动器预置，可直接连接。")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    SecureField("管理员密钥（仅本次连接）", text: $model.token)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 320)
                        .onSubmit { if !model.token.isEmpty { model.connect() } }
                }
                Button("连接") { model.connect() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.busy || (!model.demo && model.token.isEmpty))
            }
            Text(model.status == "未连接" ? "" : model.status)
                .font(.footnote)
                .foregroundStyle(model.status.contains("无权限") ? Color.orange : Color.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 侧栏

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索设备名或 ID", text: $model.query)
                    .textFieldStyle(.plain)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            .padding(.horizontal, 12).padding(.top, 12)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(filteredDevices, id: \.record_id) { device in
                        DeviceRow(device: device)
                            .contentShape(Rectangle())
                            .onTapGesture { model.select(device.record_id) }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(model.selection == device.record_id
                                          ? Color.accentColor.opacity(0.18) : Color.clear)
                            )
                    }
                }
                .padding(.horizontal, 4).padding(.vertical, 8)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text(model.status).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                Button {
                    model.edit()
                } label: {
                    Label("新建设备", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .disabled(model.busy || model.issued != nil)
                if model.demo {
                    Text("仅限本机试用，关闭窗口会删除演示设备和临时密钥。")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(12)
        }
        .frame(width: 260)
        .background(VisualEffectView(material: .sidebar))
    }

    private var filteredDevices: [AdminSnapshot.Device] {
        model.rows.filter {
            model.query.isEmpty || $0.name.localizedCaseInsensitiveContains(model.query)
                || $0.device_id.localizedCaseInsensitiveContains(model.query)
        }
    }

    // MARK: 详情

    private var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.connected, model.issued == nil, !model.showingHistory {
                Picker("", selection: Binding(
                    get: { model.detailTab },
                    set: { model.switchDetailTab($0) })) {
                    ForEach(AdminDetailTab.allCases) { tab in Text(tab.rawValue).tag(tab) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("详情页")
                .fixedSize()
                .padding(.bottom, 18)
            }
            Group {
                if let issued = model.issued { issuedCard(issued) }
                else if model.showingHistory { historyCard }
                else if model.detailTab == .proxy { ProxyTab(list: ProxyList.shared, model: model) }
                else if let device = model.selectedDevice { deviceSection(device) }
                else {
                    VStack(spacing: 10) {
                        Image(systemName: "sidebar.leading")
                            .font(.system(size: 40)).foregroundStyle(.secondary)
                        Text("从左侧选择设备").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
    }

    private func deviceSection(_ device: AdminSnapshot.Device) -> some View {
        ScrollView {
            DetailPanel(name: device.name, icon: "desktopcomputer",
                        state: device.revoked ? "已停用" : device.online ? "在线" : "离线",
                        color: device.online && !device.revoked ? .green : .secondary) {
                SettingsRow("设备名称") {
                    TextField("设备名称", text: $model.draftName)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: SettingsRowMetrics.fieldWidth)
                    Button("保存名称") { model.rename(device, to: model.draftName) }
                        .disabled(model.busy || device.revoked || model.draftName.isEmpty)
                }
                .controlSize(.large)
                fieldRow("设备 ID", device.device_id)
                fieldRow("记录 ID", device.record_id)
                Divider().padding(.vertical, 2)
                fieldRow("创建时间", Self.deviceTime(ms: device.created_ms))
                fieldRow("最近上报", device.last_seen_ms == 0 ? "尚未上报" : Self.deviceTime(ms: device.last_seen_ms))
                networkRows(device)
                fieldRow("记录版本", "v\(String(device.revision))")
                SettingsRow("连接状态") {
                    Text(device.sides.npc ? "NPC 已连接" : "NPC 未连接")
                    Text("·").foregroundStyle(.secondary)
                    Text(device.sides.mac ? "Mac 已连接" : "Mac 未连接")
                }
                Divider().padding(.vertical, 2)
                HStack(spacing: 12) {
                    Button {
                        model.confirm(device, remove: false)
                    } label: {
                        Label("轮换密钥", systemImage: "arrow.triangle.2.circlepath")
                    }
                    Spacer()
                    Button(role: .destructive) {
                        model.confirm(device, remove: true)
                    } label: {
                        Label("删除设备", systemImage: "trash").foregroundStyle(.red)
                    }
                }
                .disabled(model.busy)
            }
        }
    }

    private func fieldRow(_ title: String, _ value: String) -> some View {
        SettingsRow(title) {
            Text(value)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(1).truncationMode(.middle)
                .help(value)
        }
    }

    @ViewBuilder
    private func networkRows(_ device: AdminSnapshot.Device) -> some View {
        if let network = device.npc_network {
            SettingsRow(device.online ? "公网 IP" : "上次公网 IP") {
                Text(network.ip)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(1).truncationMode(.middle)
                    .help(network.ip)
                Button {
                    let board = NSPasteboard.general
                    board.clearContents()
                    board.setString(network.ip, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制公网 IP")
                .help("复制公网 IP")
            }
            let place = Self.placeText(network)
            SettingsRow("IP 归属地") {
                Text(place.isEmpty ? "未知" : place)
                    .textSelection(.enabled)
                    .lineLimit(2).help(place)
            }
            if network.organization != nil || network.asn != nil {
                SettingsRow("网络组织") {
                    if let organization = network.organization {
                        Text(organization)
                            .textSelection(.enabled)
                            .lineLimit(1).truncationMode(.middle)
                            .help(organization)
                    }
                    if let asn = network.asn {
                        Text("AS\(String(asn))").font(.system(.callout, design: .monospaced))
                            .foregroundStyle(.secondary).fixedSize().textSelection(.enabled)
                    }
                }
            }
        } else {
            SettingsRow("公网 IP") {
                Text("暂无记录").foregroundStyle(.secondary)
            }
        }
    }

    /// R13G：归属地文案：国家码转简体中文，省/市保留原文，去相邻重复。
    private static func placeText(_ network: AdminSnapshot.Network) -> String {
        var parts: [String] = []
        if let country = network.country, !country.isEmpty {
            parts.append(Locale(identifier: "zh_CN").localizedString(forRegionCode: country) ?? country)
        }
        for part in [network.region, network.city] {
            if let part, !part.isEmpty { parts.append(part) }
        }
        var unique: [String] = []
        for part in parts where unique.last != part { unique.append(part) }
        return unique.joined(separator: " · ")
    }

    private func issuedCard(_ issued: AdminClient.Issued) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("请立即保存设备密钥，关闭后无法再次查看。", systemImage: "key.horizontal")
                .font(.body.weight(.semibold))
            Text(issued.key)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor)))
            Text("设备 \(issued.device_id)")
                .font(.system(.footnote, design: .monospaced)).foregroundStyle(.secondary)
            Button("已保存，隐藏密钥") { model.dismissKey() }
        }
        .padding(12)
        .frame(maxWidth: 480, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("操作记录").font(.headline)
                Spacer()
                Text("最近 30 天 · 最多 50 条 · UTC 时间")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if model.events.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                    Text(model.busy ? "正在读取…" : "暂无操作记录").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.events.indices, id: \.self) { index in
                            let event = model.events[index]
                            HStack(spacing: 10) {
                                Text(event.utcTime)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Text(event.actionTitle).frame(width: 64, alignment: .leading)
                                Text(event.record_id)
                                    .font(.system(.caption, design: .monospaced))
                                    .lineLimit(1).truncationMode(.middle)
                                    .textSelection(.enabled)
                                Spacer()
                                Text(event.resultTitle)
                                    .foregroundStyle(event.result == "success" ? Color.secondary : Color.orange)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 6)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }

    /// 设备详情固定使用东八区，毫秒直接取自原始时间戳。
    private static func deviceTime(ms: Int64) -> String {
        let comps = Calendar(identifier: .gregorian).dateComponents(
            in: TimeZone(secondsFromGMT: 8 * 3600)!,
            from: Date(timeIntervalSince1970: TimeInterval(ms / 1000)))
        return String(format: "%04d-%02d-%02d %02d:%02d:%02d.%03d +08:00",
                      comps.year ?? 0, comps.month ?? 0, comps.day ?? 0,
                      comps.hour ?? 0, comps.minute ?? 0, comps.second ?? 0, Int(ms % 1000))
    }
}

/// 侧栏设备行：两行式（名称 + 状态·版本），已撤销置灰并带「已停用」标签。
private struct DeviceRow: View {
    let device: AdminSnapshot.Device

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(device.online ? Color.accentColor : Color(nsColor: .systemGray))
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(device.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(device.revoked ? Color.secondary : Color.primary)
                    if device.revoked {
                        Text("已停用")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color(nsColor: .systemGray)))
                    }
                }
                Text("\(device.online ? "在线" : "离线") · v\(String(device.revision))")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

/// R12H：侧栏系统材质容器（NSVisualEffectView 桥接，深浅模式自动跟随）。
private struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

// 设备和代理共用标题、标签列与操作区基线。
private enum SettingsRowMetrics {
    static let labelWidth: CGFloat = 80
    static let gap: CGFloat = 12
    static let fieldWidth: CGFloat = 320
    static let inset = labelWidth + gap
}

private struct SettingsRow<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack(spacing: SettingsRowMetrics.gap) {
            Text(title).foregroundStyle(.secondary)
                .frame(width: SettingsRowMetrics.labelWidth, alignment: .leading)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DetailPanel<Content: View>: View {
    let name: String
    let icon: String
    let state: String
    let color: Color
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                Text(name).font(.title3.weight(.semibold))
                    .lineLimit(1).truncationMode(.middle).help(name)
                Spacer(minLength: 4)
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(state).font(.callout.weight(.medium))
                }
                .fixedSize()
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(color.opacity(0.10), in: Capsule())
            }
            .padding(.vertical, 16)
            Divider()
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(.vertical, 22)
        }
        .padding(.horizontal, 22)
        // R13E：卡片宽度弹性撑满可用宽度（不再固定 760 上限）。
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.10)))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ProxySettingsFields: View {
    @Binding var port: String
    @Binding var username: String
    @Binding var password: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsRow("监听端口") {
                TextField("1080", text: $port)
                    .accessibilityLabel("监听端口")
            }
            SettingsRow("用户名") {
                TextField("可选", text: $username)
                    .accessibilityLabel("用户名")
            }
            SettingsRow("密码") {
                SecureField("可选", text: $password)
                    .accessibilityLabel("密码")
            }
        }
        .textFieldStyle(.roundedBorder)
        .controlSize(.large)
        .frame(maxWidth: SettingsRowMetrics.inset + SettingsRowMetrics.fieldWidth)
    }
}

private struct ProxyAction: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .frame(minWidth: 78)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .fixedSize()
    }
}

/// R12I：详情区「本机代理」标签：与 ⌘P 窗口共享同一 ProxyList 的快捷配置。
/// R12J：密钥可从钥匙串按选中设备填充（可手动覆盖，来源提示）。
private struct ProxyTab: View {
    @ObservedObject var list: ProxyList
    let model: AdminWindow

    /// R12M：主窗口按「侧栏选中设备」组织代理——不显示「代理 N」下拉与预填端口。
    private var deviceItem: ProxyController? {
        guard let device = model.selectedDevice else { return nil }
        return list.items.first { $0.deviceID == device.device_id }
    }

    var body: some View {
        if let device = model.selectedDevice {
            // R13E：GeometryReader 提供可用高度，代理卡与「最近请求」日志随窗口自适应。
            GeometryReader { proxy in
                ScrollView {
                    DeviceProxyCard(device: device, item: deviceItem, list: list, model: model,
                                    availableHeight: proxy.size.height)
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "network")
                    .font(.system(size: 40)).foregroundStyle(.secondary)
                Text("从左侧选择设备后可开启本机代理。")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct DeviceProxyCard: View {
    let device: AdminSnapshot.Device
    let item: ProxyController?
    @ObservedObject var list: ProxyList
    @ObservedObject var model: AdminWindow
    /// R13E：代理页可用高度（GeometryReader 提供），供请求日志自适应。
    var availableHeight: CGFloat = 480

    private var storedKey: String? { model.keyStore.load(record: device.record_id) }

    var body: some View {
        let running = item?.running == true
        let starting = item?.starting == true
        return DetailPanel(name: device.name, icon: "network",
                           state: running ? "运行中" : starting ? "连接中" : "未启动",
                           color: running ? .green : starting ? .accentColor : .secondary) {
            if let item {
                DeviceProxyItemCard(item: item, list: list, model: model, device: device,
                                    availableHeight: availableHeight)
            } else {
                ProxySettingsFields(port: $model.draftPort, username: $model.draftUser, password: $model.draftPass)
                VStack(alignment: .leading, spacing: 10) {
                    if storedKey != nil {
                        ProxyAction(title: "启动", icon: "play.fill", action: beginStart)
                    } else {
                        ProxyAction(title: "轮换密钥并启动", icon: "arrow.triangle.2.circlepath", action: rotateAndStart)
                            .disabled(!model.connected || model.busy)
                        if model.connected {
                            Text("本机未保存设备密钥。轮换后旧密钥会失效。")
                                .font(.footnote).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.leading, SettingsRowMetrics.inset)
            }
        }
    }

    private func beginStart() {
        list.add()
        guard let item = list.items.last else { return }
        item.keyHex = storedKey ?? ""
        // R12N：首启前配置的认证草稿随条目带入。
        item.username = model.draftUser
        item.password = model.draftPass
        list.start(item)
    }

    private func rotateAndStart() {
        let port = UInt16(model.draftPort) ?? 1080
        model.rotateAndStartProxy(device, port: port)
    }
}

/// R12M：已有条目的设备代理卡（绑定条目的端口/凭据/状态/日志）。
private struct DeviceProxyItemCard: View {
    @ObservedObject var item: ProxyController
    @ObservedObject var list: ProxyList
    let model: AdminWindow
    let device: AdminSnapshot.Device
    /// R13E：代理页可用高度，请求日志高度随之自适应。
    var availableHeight: CGFloat = 480

    private var storedKey: String? { model.keyStore.load(record: device.record_id) }
    private var readyKey: Bool {
        if storedKey != nil { return true }
        if let id = item.deviceID, id == device.device_id, !item.keyHex.isEmpty { return true }
        return false
    }

    var body: some View {
        ProxySettingsFields(port: $item.portText, username: $item.username, password: $item.password)
            .disabled(item.busy)
        VStack(alignment: .leading, spacing: 10) {
            if item.running {
                HStack(spacing: 12) {
                    ProxyAction(title: "停止", icon: "stop.fill") { item.stop() }
                        .tint(.red)
                    Text("127.0.0.1:\(String(item.listenPort))")
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                }
            } else if item.starting {
                HStack(spacing: 12) {
                    Button("取消") { item.stop() }.controlSize(.large)
                    ProgressView().controlSize(.small)
                }
            } else if readyKey {
                ProxyAction(title: "启动", icon: "play.fill") {
                    if item.keyHex.isEmpty, let stored = storedKey { item.keyHex = stored }
                    list.start(item)
                }
                .disabled(list.problem(for: item) != nil)
            } else {
                ProxyAction(title: "轮换密钥并启动", icon: "arrow.triangle.2.circlepath") {
                    model.rotateAndStartProxy(device, port: item.requestedPort ?? 1080)
                }
                .disabled(!model.connected || model.busy)
                DisclosureGroup("手动输入密钥") { manualKeyField }
            }
            if let issue = list.problem(for: item), showIssue(issue) {
                Text(issue).font(.footnote).foregroundStyle(.orange)
            } else if !item.busy && !item.statusText.isEmpty && item.statusText != "已停止" {
                Text(item.statusText).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, SettingsRowMetrics.inset)
        if !item.entries.isEmpty { requestLog }
    }

    /// 端口留空不算错误（默认 1080 由 start 兜底）。
    private func showIssue(_ issue: String) -> Bool {
        !(issue.hasPrefix("端口") && item.portText.isEmpty)
    }

    @ViewBuilder
    private var manualKeyField: some View {
        VStack(alignment: .leading, spacing: 6) {
            SecureField("粘贴此设备的 64 位设备密钥", text: $item.keyHex)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 10) {
                if let stored = storedKey, item.keyHex != stored {
                    Button("从钥匙串填充") { item.keyHex = stored }
                }
                if ProxyController.parseKey(item.keyHex) != nil, storedKey != item.keyHex {
                    Button("保存到钥匙串") {
                        model.keyStore.save(key: item.keyHex, record: device.record_id)
                        model.bumpKeyStore()
                    }
                }
                Spacer()
            }
            .buttonStyle(.link)
            Text("密钥丢失？用「轮换密钥并启动」即可，无需旧密钥；设备端 npc 用新密钥重编。")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }

    /// R13E：日志高度随窗口自适应（卡内其余内容约 340pt，保底 96、上限 720）。
    private var logHeight: CGFloat {
        min(max(availableHeight - 340, 96), 720)
    }

    @ViewBuilder
    private var requestLog: some View {
        Divider()
        VStack(alignment: .leading, spacing: 6) {
            Text("最近请求 · \(String(item.entries.count))").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(item.entries.reversed(), id: \.id) { entry in
                        HStack(spacing: 8) {
                            Text(entry.time).font(.system(.caption2, design: .monospaced))
                                .fixedSize()
                                .frame(width: 64, alignment: .leading)
                            // R13E：长目标截断中段，不挤压时间与结果列。
                            Text(entry.target).font(.system(.caption2, design: .monospaced))
                                .lineLimit(1).truncationMode(.middle)
                                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                                .help(entry.target)
                            Text(entry.outcome.rawValue).font(.caption2)
                                .foregroundStyle(entry.outcome == .established ? Color.secondary : Color.orange)
                                .fixedSize()
                                .frame(width: 60, alignment: .trailing)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // R13E：右侧留出滚动条位置，不遮住结果列。
                .padding(.trailing, 10)
            }
            .frame(height: logHeight)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor)))
        }
    }
}
