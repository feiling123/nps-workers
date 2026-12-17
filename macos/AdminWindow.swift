import AppKit
import SwiftUI

@MainActor
final class AdminWindow: NSObject, ObservableObject, NSWindowDelegate {
    @Published var token = ""
    @Published var query = ""
    @Published private(set) var rows: [AdminSnapshot.Device] = []
    @Published private(set) var status = "未连接"
    @Published private(set) var connected = false
    @Published private(set) var busy = false
    @Published private(set) var issued: AdminClient.Issued?
    @Published private(set) var showingHistory = false
    @Published private(set) var events: [AdminAudit.Event] = []
    @Published private(set) var notice = ""
    private var dialogOpen = false
    private var job: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var window: NSWindow?
    private let client: AdminClient
    let demo: Bool
    var address: String { client.endpoint.absoluteString }

    init(localPort: UInt16? = nil) {
        demo = localPort != nil
        let host = RelayConfig.host == "::1" ? "[::1]" : RelayConfig.host
        let scheme = RelayConfig.tls ? "https" : "http"
        let base = localPort.map { "http://127.0.0.1:\($0)" } ?? "\(scheme)://\(host):\(RelayConfig.port)"
        client = AdminClient(endpoint: URL(string: base)!)
        super.init()
    }

    func show(testing: Bool = false) {
        if window == nil {
            let panel = NSWindow(contentViewController: NSHostingController(rootView: AdminView(model: self)))
            panel.title = "NPS · 中继设备管理"
            panel.setContentSize(NSSize(width: 820, height: 530))
            panel.styleMask.insert(.resizable)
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
        guard demo else { return }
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
                let peer = AdminClient(endpoint: client.endpoint)
                do { try await peer.update(key, device: original, name: "另一端保存") }
                catch { exit(2) }
                perform { [self] in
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
                print("PASS: admin window conflict recovery, audit, duplicate refresh and disconnect during request")
                exit(0)
            }
        } else { NSApp.activate(ignoringOtherApps: true) }
    }

    func disconnect() {
        timer?.cancel()
        job?.cancel()
        token = ""
        query = ""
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
        guard !busy && !connected else { return }
        connected = true
        status = "正在读取设备…"
        refresh()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                self?.refresh()
            }
        }
    }

    func refresh() {
        guard !dialogOpen else { return }
        perform(writing: false) { nil }
    }

    private func perform(writing: Bool = true, _ change: @escaping @MainActor () async throws -> AdminClient.Issued?) {
        guard connected && !busy && issued == nil else { return }
        busy = true
        if writing { notice = "" }
        job = Task {
            defer { if !Task.isCancelled { busy = false } }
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

    func confirm(_ device: AdminSnapshot.Device, remove: Bool) {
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
        perform { [self] in
            if remove {
                try await client.remove(token, device: device)
                return nil
            }
            return try await client.issue(token, replacing: device)
        }
    }
}

private struct AdminView: View {
    @ObservedObject var model: AdminWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(model.demo ? "本地演示" : "中继设备").font(.title2.bold())
                Text(model.address).foregroundColor(.secondary)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                if model.connected && model.issued == nil {
                    Button(model.showingHistory ? "返回设备" : "操作记录") { model.toggleHistory() }.disabled(model.busy)
                }
                if model.connected && !model.demo {
                    Button("断开") { model.disconnect() }.disabled(model.busy || model.issued != nil)
                }
            }
            if !model.connected && !model.demo {
                HStack {
                    SecureField("管理员密钥（仅本次连接）", text: $model.token)
                    Button("连接") { model.connect() }.disabled(model.token.isEmpty)
                }
            }
            Text(model.status).foregroundColor(.secondary)
            if !model.notice.isEmpty {
                HStack {
                    Text(model.notice).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("知道了") { model.dismissNotice() }
                }
            }
            if let issued = model.issued {
                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("请立即保存设备密钥，关闭后无法再次查看。").bold()
                        Text(issued.key).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        Button("已保存，隐藏密钥") { model.dismissKey() }
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if model.showingHistory {
                List(model.events.indices, id: \.self) { index in
                    let event = model.events[index]
                    HStack {
                        Text(event.utcTime).font(.system(.caption, design: .monospaced))
                        Text("管理员").foregroundColor(.secondary)
                        Text(event.actionTitle).frame(width: 72, alignment: .leading)
                        Text(event.record_id).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        Spacer()
                        Text(event.resultTitle).foregroundColor(event.result == "success" ? .secondary : .orange)
                    }.padding(.vertical, 6)
                }
                .overlay {
                    if model.events.isEmpty && !model.busy && model.status.hasPrefix("最近") { Text("暂无操作记录") }
                }
            } else if model.connected {
                HStack {
                    TextField("按名称或设备 ID 搜索", text: $model.query)
                    Button("刷新") { model.refresh() }.disabled(model.busy)
                    Button("新建设备") { model.edit() }.disabled(model.busy)
                }
                List(model.rows.filter { model.query.isEmpty || $0.name.localizedCaseInsensitiveContains(model.query)
                    || $0.device_id.localizedCaseInsensitiveContains(model.query) }, id: \.record_id) { device in
                    HStack {
                        Text(device.revoked ? "已停用" : device.online ? "在线" : "离线")
                            .foregroundColor(device.online ? .green : .secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(device.name).bold().lineLimit(1)
                            Text(device.device_id).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            Text("记录 \(device.record_id.prefix(8)) · 版本 \(device.revision)")
                                .font(.caption).foregroundColor(.secondary).help(device.record_id)
                            Text(device.last_seen_ms == 0 ? "尚未上报" : "最近上报 " +
                                 Date(timeIntervalSince1970: Double(device.last_seen_ms)/1000).formatted())
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("改名") { model.edit(device) }.disabled(device.revoked)
                        Button("轮换密钥") { model.confirm(device, remove: false) }
                        Button("删除", role: .destructive) { model.confirm(device, remove: true) }
                    }.padding(.vertical, 5).buttonStyle(.bordered).disabled(model.busy)
                }
            }
            Spacer(minLength: 0)
            Text(model.demo ? "仅限本机试用，关闭窗口会删除演示设备和临时密钥。" : "此窗口只显示所连接中继的设备。关闭窗口会清除本次管理凭证。")
                .font(.callout).foregroundColor(.secondary)
        }.padding(24).frame(minWidth: 710, minHeight: 390)
    }
}
