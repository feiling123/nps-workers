import AppKit
import SwiftUI
import CryptoKit
import Combine

/// 代理运行模式：Cloudflare 中继（真实 WSS）。R12I：UI 不再提供「本地演示」
/// 选项，demo 仅保留给离线模型测试（ProxyListTests）使用。
enum ProxyMode: String, CaseIterable, Identifiable {
    case demo = "本地演示"
    case cloudflare = "Cloudflare 中继"
    var id: String { rawValue }
}

/// R12J：单条代理请求日志（内存环形缓冲 200 条，不落盘、不含载荷与凭据）。
struct ProxyRequestEntry: Identifiable, Equatable {
    let id = UUID()
    let time: String      // HH:mm:ss
    let target: String    // host:port；SOCKS5 认证失败时尚未解析目标，为 "—"
    let outcome: ProxyRequestOutcome
}

/// 代理管理窗口的控制器：管理本机代理入口生命周期并发布状态。
/// 本地演示走内存回显后端；Cloudflare 模式经 RelayClient（WSS）连接
/// 设置中保存的中继地址，设备密钥由用户输入，指纹注册经
/// POST /register 完成。异步启动以代次（generation）防护：start/stop
/// 各递增一次，启动中可 stop/关窗取消；迟到的回调被拒绝并清理对应
/// 资源；中继意外断开经 setCloseHandler 通知，回主线程校验代次后复位。
@MainActor
final class ProxyController: ObservableObject, Identifiable {
    let id = UUID()
    @Published var name = ""
    @Published var portText = ""
    var displayName: String {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? "未命名代理" : label
    }
    var requestedPort: UInt16? {
        guard (1...5).contains(portText.utf8.count), portText.utf8.allSatisfy({ (48...57).contains($0) }),
              let port = UInt16(portText), port > 0 else { return nil }
        return port
    }
    @Published var mode: ProxyMode = .cloudflare
    @Published var keyHex = ""
    /// R12J：可选代理认证凭据（均空 = 无鉴权；仅内存，随条目生命周期）。
    @Published var username = ""
    @Published var password = ""
    /// R12J：请求日志（内存环形 200 条，停止清空，不落盘）。
    @Published private(set) var entries: [ProxyRequestEntry] = []
    @Published private(set) var running = false
    /// 启动中（异步握手/建监听）状态，与 running 互斥。
    @Published private(set) var starting = false
    @Published private(set) var listenPort: UInt16 = 0
    @Published private(set) var statusText = "已停止"
    @Published private(set) var logLines: [String] = ["代理未启动。"]

    private var proxy: LoopbackProxy?
    private var relay: RelayClient?
    /// 启动代次：start/stop 各递增一次，回调必须与之相等才被接受。
    private var generation = 0

    /// 当前密钥派生的设备标识；密钥非法时为空。
    var deviceID: String? {
        guard let key = Self.parseKey(keyHex) else { return nil }
        return Self.deviceID(for: key)
    }

    var canStart: Bool {
        mode == .demo || (deviceID != nil && !keyHex.isEmpty)
    }

    /// 连接或运行期间禁止切换模式/编辑密钥。
    var busy: Bool { starting || running }

    /// 启动本机代理入口（仅 127.0.0.1）。演示模式为内存回显；
    /// Cloudflare 模式握手真实中继，验证成功后按流转发；异步期间可取消。
    func start(port: UInt16 = 0) {
        guard !starting, !running, canStart else { return }
        if mode == .demo {
            do {
                let proxy = try LoopbackProxy(port: port, backend: { _ in EchoTunnel() })
                self.proxy = proxy
                running = true
                listenPort = proxy.port
                statusText = "运行中 · 本地演示链路"
                append("已监听 127.0.0.1:\(proxy.port)（SOCKS5 · HTTP CONNECT）")
                append("演示后端为内存回显。")
            } catch {
                statusText = error.localizedDescription
                append("启动失败：\(error.localizedDescription)")
            }
            return
        }
        guard let key = Self.parseKey(keyHex), let deviceID = deviceID else {
            statusText = "密钥无效"
            append("设备密钥应为 64 位十六进制（32 字节）。")
            return
        }
        guard let endpoint = AppSettings.shared.location else {
            statusText = "请先在设置中填写服务地址。"
            append(statusText)
            return
        }
        generation += 1
        let expected = generation
        starting = true
        statusText = "正在连接中继…"
        append("正在连接中继…")
        DispatchQueue.global().async { [weak self] in
            guard let self else { return }
            do {
                let relay = try RelayClient(host: endpoint.host, port: endpoint.port,
                                            tls: endpoint.tls, deviceID: deviceID, key: key,
                                            path: endpoint.relayPath)
                DispatchQueue.main.async {
                    self.startDidFinish(relay: relay, port: port, deviceID: deviceID, generation: expected)
                }
            } catch {
                DispatchQueue.main.async {
                    self.startDidFail(error, generation: expected)
                }
            }
        }
    }

    /// 主线程接受启动结果：代次不符（期间 stop/关窗）即拒绝并清理对应资源。
    private func startDidFinish(relay: RelayClient, port: UInt16, deviceID: String, generation expected: Int) {
        guard expected == generation, starting, !running else {
            relay.close()
            return
        }
        // 只在主线程确认启动仍然有效后才开放本机端口。
        let proxy: LoopbackProxy
        do {
            // R12G：把 SOCKS5/HTTP CONNECT 解析出的目标随 OPEN 帧发给 NPC 按流拨号；
            // R12J：可选认证与请求日志回调。
            proxy = try LoopbackProxy(port: port, credentials: Self.authPair(username, password),
                                      onTimeout: { [weak self] timeout in
                DispatchQueue.main.async {
                    guard let self, self.generation == expected, self.running else { return }
                    self.append(timeout.message)
                }
            }, onRequest: { [weak self] target, outcome in
                DispatchQueue.main.async { self?.recordRequest(target, outcome) }
            }, backend: { target in relay.openStream(target: target) })
        } catch {
            relay.close()
            startDidFail(error, generation: expected)
            return
        }
        self.relay = relay
        self.proxy = proxy
        // 成功激活后注册弱引用关闭回调；已断开时 RelayClient 也会立即通知。
        relay.setCloseHandler { [weak self] reason in
            DispatchQueue.main.async { self?.relayDidClose(generation: expected, reason: reason) }
        }
        starting = false
        running = true
        listenPort = proxy.port
        statusText = "运行中"
        append("中继握手通过：设备 \(deviceID)")
        append("已监听 127.0.0.1:\(proxy.port)（SOCKS5 · HTTP CONNECT）")
    }

    /// 迟到的失败回调：代次不符时忽略，不覆盖当前状态。
    private func startDidFail(_ error: Error, generation expected: Int) {
        guard expected == generation, starting, !running else { return }
        starting = false
        statusText = error.localizedDescription
        append("中继连接失败：\(error.localizedDescription)")
    }

    /// 中继意外断开（回调可能在任意线程）：回主线程校验代次并清理监听。
    private func relayDidClose(generation closed: Int, reason: RelayTermination) {
        guard closed == generation, starting || running else { return }
        proxy?.stop()
        proxy = nil
        relay = nil
        starting = false
        running = false
        listenPort = 0
        if reason == .revoked { keyHex = "" }
        statusText = reason.message
        append(reason.message)
    }

    /// 停止代理入口；启动中调用即取消本次连接（迟到回调按代次拒绝并清理）。
    /// 关闭窗口时自动调用。R12J：停止即清空请求日志。
    func stop() {
        guard starting || running else { return }
        generation += 1
        proxy?.stop()
        proxy = nil
        relay?.close()
        relay = nil
        starting = false
        running = false
        listenPort = 0
        entries = []
        statusText = "已停止"
        append("已停止监听并断开中继。")
    }

    /// R12J：可选凭据（均空 = 无鉴权，行为与现状一致）。
    static func authPair(_ user: String, _ password: String) -> (user: String, password: String)? {
        user.isEmpty && password.isEmpty ? nil : (user, password)
    }

    /// 请求日志时间格式。
    private static let entryTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    /// R12J：记录一条代理请求（环形 200，仅内存，不含载荷与凭据）。
    private func recordRequest(_ target: ProxyHandshake.Target?, _ outcome: ProxyRequestOutcome) {
        let text = target.flatMap { RelayClient.openPayload(for: $0) }
            .map { String(decoding: $0, as: UTF8.self) } ?? "—"
        entries.append(ProxyRequestEntry(time: Self.entryTime.string(from: Date()),
                                          target: text, outcome: outcome))
        if entries.count > 200 { entries.removeFirst(entries.count - 200) }
    }

    /// 向部署的中继注册当前设备指纹（HMAC 校验材料）。
    func registerDevice() {
        guard let key = Self.parseKey(keyHex), let deviceID = deviceID else {
            append("注册失败：设备密钥应为 64 位十六进制。")
            return
        }
        let fingerprint = Data(SHA256.hash(data: key)).map { String(format: "%02x", $0) }.joined()
        guard let endpoint = AppSettings.shared.location else {
            append("请先在设置中填写服务地址。")
            return
        }
        let scheme = endpoint.tls ? "https" : "http"
        let host = endpoint.host == "::1" ? "[::1]" : endpoint.host
        guard let url = URL(string: "\(scheme)://\(host):\(endpoint.port)/register/\(deviceID)") else {
            append("注册失败：中继地址非法。")
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = Data("{\"fingerprint\":\"\(fingerprint)\"}".utf8)
        append("正在提交注册请求…")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            DispatchQueue.main.async {
                if error != nil {
                    self?.append("注册失败，请检查服务设置。")
                } else if status == 204 {
                    self?.append("注册成功：指纹已登记（204）。")
                } else {
                    self?.append("注册失败，HTTP \(status)")
                }
            }
        }.resume()
    }

    private func append(_ line: String) {
        if logLines.count >= 60 { logLines.removeFirst() }
        logLines.append(line)
    }

    /// 64 位十六进制 → 32 字节。
    static func parseKey(_ text: String) -> Data? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count == 64, trimmed.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else {
            return nil
        }
        var key = Data()
        var index = trimmed.startIndex
        while index < trimmed.endIndex {
            guard let value = UInt8(trimmed[index...].prefix(2), radix: 16) else { return nil }
            key.append(value)
            index = trimmed.index(index, offsetBy: 2)
        }
        return key.count == 32 ? key : nil
    }

    /// 设备标识 = SHA256(密钥) 前 16 字节的小写十六进制（R09 约定）。
    static func deviceID(for key: Data) -> String {
        Data(SHA256.hash(data: key)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

/// 演示用内存回显隧道：实现 TunnelConnection，写入的数据稍后可回读。
final class EchoTunnel: TunnelConnection {
    private let lock = NSLock()
    private var closed = false
    private let inbox = RelayInbox(budget: RelayReceiveBudget(bytes: RelayInbox.maximum))
    private let signal = DispatchSemaphore(value: 0)

    func read(max: Int) -> Data? {
        while true {
            lock.lock()
            if closed { lock.unlock(); return nil }
            if let chunk = inbox.take(max) {
                lock.unlock()
                return chunk
            }
            lock.unlock()
            guard signal.wait(timeout: .now() + 30) == .success else { return nil }
        }
    }

    @discardableResult
    func write(_ data: Data) -> Bool {
        lock.lock()
        if closed { lock.unlock(); return false }
        let accepted = inbox.append(data)
        if !accepted { closed = true }
        lock.unlock()
        signal.signal()
        return accepted
    }

    func close() {
        lock.lock()
        closed = true
        lock.unlock()
        signal.signal()
    }
}

/// 代理管理窗口：SwiftUI 承载于 AppKit 窗口，参考 ChatGPT 的深色
/// 卡片风格（侧栏 + 留白 + 圆角卡片 + 状态点）。
@MainActor
final class ProxyWindow: NSObject, NSWindowDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 870, height: 580),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
    /// R12I：默认与主窗口代理页共享同一 ProxyList；测试可注入独立实例。
    private let list: ProxyList

    init(list: ProxyList) {
        self.list = list
        super.init()
        window.title = "网络代理"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentMinSize = NSSize(width: 800, height: 550)
        window.center()
        let hosting = NSHostingView(rootView: ProxyView(list: list))
        hosting.autoresizingMask = [.width, .height]
        hosting.frame = window.contentView!.bounds
        window.contentView!.addSubview(hosting)
    }

    func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    /// 仅在应用自检中使用。窗口保持隐藏，不启动任何连接。
    /// R12I：空列表起步，自行 add() 三台后沿用原断言。
    func checkUI() -> Bool {
        window.contentView?.layoutSubtreeIfNeeded()
        guard list.items.isEmpty, list.selectedID == nil else { return false }
        list.add()
        list.add()
        list.add()
        list.selectedID = list.items.first?.id
        guard list.items.map(\.portText) == ["1080", "1081", "1082"],
              list.selected === list.items.first, list.runningCount == 0 else { return false }
        list.selectedID = list.items[1].id
        list.add()
        guard let added = list.selected, list.items.count == 4 else { return false }
        list.remove(added)
        guard list.items.count == 3, list.selected === list.items.last else { return false }
        for item in list.items {
            item.keyHex = String(repeating: "ab", count: 32)
            item.username = "u"
            item.password = "p"
        }
        window.close()
        return list.items.allSatisfy { !$0.busy && $0.keyHex.isEmpty
            && $0.username.isEmpty && $0.password.isEmpty && $0.entries.isEmpty }
    }

    /// 关闭窗口即停止代理并清空设备密钥（R06 语义：不留后台与凭证）。
    func windowWillClose(_ notification: Notification) {
        list.close()
    }
}

private struct ProxyView: View {
    @ObservedObject var list: ProxyList

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 12) {
                HStack {
                    Text("本机代理").font(.headline)
                    Spacer()
                    Text("\(String(list.runningCount)) / \(String(list.items.count)) 运行中")
                        .foregroundStyle(.secondary).font(.caption)
                }
                .padding(.horizontal, 10)
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 5) {
                            ForEach(list.items) { item in
                                ProxyRow(list: list, item: item).id(item.id)
                            }
                        }
                    }
                    .onReceive(list.$selectedID.removeDuplicates()) { id in
                        if let id { scroll.scrollTo(id) }
                    }
                }
                Divider()
                HStack {
                    Button { list.add() } label: { Label("添加代理", systemImage: "plus") }
                        .disabled(!list.canAdd)
                    Spacer()
                    Button("全部停止") { list.stopAll() }
                        .disabled(!list.items.contains(where: { $0.busy }))
                }
                .padding(.horizontal, 6)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 18)
            .frame(width: 256)
            .background(ProxySidebarMaterial())
            Divider()
            if let item = list.selected {
                ProxyDetail(list: list, item: item).id(item.id)
            } else {
                VStack(spacing: 15) {
                    Image(systemName: "network").font(.largeTitle)
                    Text("添加一条本机代理，选择要连接的设备。")
                    Button("添加代理") { list.add() }.buttonStyle(.borderedProminent)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct ProxyRow: View {
    @ObservedObject var list: ProxyList
    @ObservedObject var item: ProxyController

    var body: some View {
        HStack(spacing: 8) {
            Button { list.selectedID = item.id } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Circle().fill(item.running ? Color.accentColor : item.starting ? .orange : .gray)
                            .frame(width: 7, height: 7)
                        Text(item.displayName).fontWeight(.medium).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(item.starting ? "连接中" : item.running ? "运行中" : "已停止")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Text("127.0.0.1:\(item.busy ? String(item.requestedPort ?? 0) : item.portText)")
                        .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button {
                if item.busy { item.stop() }
                else {
                    list.selectedID = item.id
                    list.start(item)
                }
            } label: {
                Image(systemName: item.busy ? "stop.circle.fill" : "play.circle")
                    .font(.title2).foregroundStyle(item.busy ? Color.red : Color.accentColor)
            }
            .buttonStyle(.plain)
            .help(item.busy ? "停止 \(item.displayName)" : "选择并启动 \(item.displayName)")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10)
            .fill(list.selectedID == item.id ? Color.accentColor.opacity(0.25) : .clear))
    }
}

private struct ProxyDetail: View {
    @ObservedObject var list: ProxyList
    @ObservedObject var item: ProxyController
    private func confirmRemoval() {
        let alert = NSAlert()
        alert.messageText = "移除 \(item.displayName)？"
        alert.informativeText = "将停止此代理并清空这条记录的密钥。中继上的设备保持不变。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "移除")
        if alert.runModal() == .alertSecondButtonReturn { list.remove(item) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(item.displayName).font(.title2.bold()).lineLimit(1)
                Spacer()
                Button(action: confirmRemoval) { Image(systemName: "trash") }
                    .help("移除此本机代理")
            }
            HStack(spacing: 16) {
                VStack(alignment: .leading) {
                    Text("本机名称").font(.caption).foregroundStyle(.secondary)
                    TextField("例如 NPC-A · 家庭", text: $item.name)
                }
                VStack(alignment: .leading) {
                    Text("本机监听端口").font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 4) {
                        Text("127.0.0.1:").monospacedDigit().foregroundStyle(.secondary)
                        TextField("1080", text: $item.portText).frame(width: 80)
                    }
                }
            }
            .textFieldStyle(.roundedBorder).controlSize(.large).disabled(item.busy)
            HStack(spacing: 16) {
                VStack(alignment: .leading) {
                    Text("用户名").font(.caption).foregroundStyle(.secondary)
                    TextField("可选", text: $item.username).accessibilityLabel("用户名")
                }
                VStack(alignment: .leading) {
                    Text("密码").font(.caption).foregroundStyle(.secondary)
                    SecureField("可选", text: $item.password).accessibilityLabel("密码")
                }
            }
            .textFieldStyle(.roundedBorder).controlSize(.large).disabled(item.busy)
            configuration
            HStack(spacing: 14) {
                Button(item.starting ? "取消连接" : item.running ? "停止代理" : "启动代理") {
                    if item.busy { item.stop() } else { list.start(item) }
                }
                .controlSize(.large).buttonStyle(.borderedProminent)
                .tint(item.busy ? .red : .accentColor)
                .disabled(!item.busy && list.problem(for: item) != nil)
                if item.running {
                    let address = "127.0.0.1:\(item.listenPort)"
                    Text(address).font(.system(.body, design: .monospaced))
                        .textSelection(.enabled).foregroundStyle(Color.accentColor)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(address, forType: .string)
                    } label: { Image(systemName: "doc.on.doc") }.help("复制本机地址")
                } else {
                    let issue = list.problem(for: item)
                    Text(issue ?? item.statusText).font(.callout)
                        .foregroundStyle(issue == nil ? Color.secondary : .orange).lineLimit(2)
                }
            }
            Divider()
            HStack {
                Text("请求日志").font(.headline)
                Spacer()
                Text("最近 200 条 · 仅内存").font(.caption).foregroundStyle(.secondary)
            }
            if item.entries.isEmpty {
                Text("暂无请求").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(item.entries.suffix(50).reversed(), id: \.id) { entry in
                            HStack(spacing: 10) {
                                Text(entry.time).font(.system(.caption, design: .monospaced))
                                Text(entry.target).font(.system(.caption, design: .monospaced))
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(entry.outcome.rawValue).font(.caption)
                                    .foregroundStyle(entry.outcome == .established ? Color.secondary : Color.orange)
                            }
                        }
                    }
                }
                .frame(maxHeight: 160)
            }
            Divider()
            HStack {
                Text("连接记录").font(.headline)
                Spacer()
                Text("SOCKS5  /  HTTP CONNECT").font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(item.logLines.reversed().enumerated()), id: \.offset) { _, line in
                        Text(line).font(.callout).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Label("仅本机可用。关闭窗口会停止全部代理并清空密钥。", systemImage: "lock")
                .foregroundStyle(.secondary).font(.caption)
        }.padding(24)
    }

    private var configuration: some View {
        VStack(alignment: .leading, spacing: 10) {
            if item.mode == .cloudflare {
                HStack {
                    SecureField("粘贴此 NPC 的 64 位设备密钥", text: $item.keyHex)
                        .textFieldStyle(.roundedBorder).controlSize(.large).disabled(item.busy)
                    Button("旧版注册指纹") { item.registerDevice() }
                        .disabled(item.busy || item.deviceID == nil)
                        .help("仅用于未启用管理员密钥的旧版注册流程")
                }
                Text(item.deviceID.map { "设备 \($0.prefix(12))… · 目标按流转发给 NPC 拨号" }
                     ?? "使用 ⌘D 创建的设备密钥。SOCKS5/HTTP CONNECT 目标按流转发给 NPC，在其可达网络内代为连接。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Label("本地演示", systemImage: "desktopcomputer")
                Text("本机内存回显，不连接中继或 NPC。").foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 116, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
    }
}

/// R13E：侧栏系统材质（NSVisualEffectView 桥接，深浅色自动跟随，与管理窗口一致）。
private struct ProxySidebarMaterial: NSViewRepresentable {
    let material: NSVisualEffectView.Material = .sidebar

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
