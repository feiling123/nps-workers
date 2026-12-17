import AppKit
import SwiftUI
import CryptoKit

/// 代理运行模式：本地演示（内存回显后端）或 Cloudflare 中继（真实 WSS）。
enum ProxyMode: String, CaseIterable, Identifiable {
    case demo = "本地演示"
    case cloudflare = "Cloudflare 中继"
    var id: String { rawValue }
}

/// 代理管理窗口的控制器：管理本机代理入口生命周期并发布状态。
/// 本地演示走内存回显后端；Cloudflare 模式经 RelayClient（WSS）连接
/// build.sh 配置的中继地址，设备密钥由用户输入，指纹注册经
/// POST /register 完成。
@MainActor
final class ProxyController: ObservableObject {
    @Published var mode: ProxyMode = .demo
    @Published var keyHex = ""
    @Published private(set) var running = false
    @Published private(set) var listenPort: UInt16 = 0
    @Published private(set) var statusText = "已停止"
    @Published private(set) var logLines: [String] = ["代理未启动。"]

    private var proxy: LoopbackProxy?
    private var relay: RelayClient?

    /// 当前密钥派生的设备标识；密钥非法时为空。
    var deviceID: String? {
        guard let key = Self.parseKey(keyHex) else { return nil }
        return Self.deviceID(for: key)
    }

    /// 中继地址描述（UI 展示用，含注入的中继路径）。
    var relayEndpoint: String {
        let host = RelayConfig.wsHost == "::1" ? "[::1]" : RelayConfig.wsHost
        let scheme = RelayConfig.wsTLS ? "wss" : "ws"
        return "\(scheme)://\(host):\(RelayConfig.wsPort)\(RelayConfig.wsPath)"
    }

    var canStart: Bool {
        mode == .demo || (deviceID != nil && !keyHex.isEmpty)
    }

    /// 启动本机代理入口（仅 127.0.0.1）。演示模式为内存回显；
    /// Cloudflare 模式握手真实中继，验证成功后按流转发。
    func start() {
        guard !running, canStart else { return }
        if mode == .demo {
            do {
                let proxy = try LoopbackProxy(backend: { _ in EchoTunnel() })
                self.proxy = proxy
                running = true
                listenPort = proxy.port
                statusText = "运行中 · 本地演示链路"
                append("已监听 127.0.0.1:\(proxy.port)（SOCKS5 · HTTP CONNECT）")
                append("演示后端为内存回显。")
            } catch {
                statusText = "启动失败"
                append("启动失败：\(error.localizedDescription)")
            }
            return
        }
        guard let key = Self.parseKey(keyHex), let deviceID = deviceID else {
            statusText = "密钥无效"
            append("设备密钥应为 64 位十六进制（32 字节）。")
            return
        }
        append("正在连接 \(relayEndpoint) …")
        DispatchQueue.global().async { [weak self] in
            guard let self else { return }
            do {
                let relay = try RelayClient(host: RelayConfig.wsHost, port: RelayConfig.wsPort,
                                            tls: RelayConfig.wsTLS, deviceID: deviceID, key: key,
                                            path: RelayConfig.wsPath)
                let proxy = try LoopbackProxy(backend: { _ in relay.openStream() })
                DispatchQueue.main.async {
                    self.relay = relay
                    self.proxy = proxy
                    self.running = true
                    self.listenPort = proxy.port
                    self.statusText = "运行中 · \(RelayConfig.wsHost)\(RelayConfig.wsPath)"
                    self.append("中继握手通过：设备 \(deviceID)")
                    self.append("已监听 127.0.0.1:\(proxy.port)（SOCKS5 · HTTP CONNECT）")
                }
            } catch {
                DispatchQueue.main.async {
                    self.statusText = "中继连接失败"
                    self.append("中继连接失败：\(error.localizedDescription)")
                }
            }
        }
    }

    /// 停止代理入口；关闭窗口时自动调用。
    func stop() {
        guard running else { return }
        proxy?.stop()
        proxy = nil
        relay?.close()
        relay = nil
        running = false
        statusText = "已停止"
        append("已停止监听并断开中继。")
    }

    func toggle() { running ? stop() : start() }

    /// 向部署的中继注册当前设备指纹（HMAC 校验材料）。
    func registerDevice() {
        guard let key = Self.parseKey(keyHex), let deviceID = deviceID else {
            append("注册失败：设备密钥应为 64 位十六进制。")
            return
        }
        let fingerprint = Data(SHA256.hash(data: key)).map { String(format: "%02x", $0) }.joined()
        let scheme = RelayConfig.wsTLS ? "https" : "http"
        let host = RelayConfig.wsHost == "::1" ? "[::1]" : RelayConfig.wsHost
        guard let url = URL(string: "\(scheme)://\(host):\(RelayConfig.wsPort)/register/\(deviceID)") else {
            append("注册失败：中继地址非法。")
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = Data("{\"fingerprint\":\"\(fingerprint)\"}".utf8)
        append("注册设备 \(deviceID) 到 \(RelayConfig.wsHost) …")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            DispatchQueue.main.async {
                if let error {
                    self?.append("注册失败：\(error.localizedDescription)")
                } else if status == 204 {
                    self?.append("注册成功：指纹已登记（204）。")
                } else {
                    let body = String(decoding: data ?? Data(), as: UTF8.self)
                    self?.append("注册失败：HTTP \(status) \(body.prefix(80))")
                }
            }
        }.resume()
    }

    private func append(_ line: String) {
        logLines.append(line)
    }

    /// 64 位十六进制 → 32 字节。
    static func parseKey(_ text: String) -> Data? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 64, trimmed.allSatisfy({ $0.isHexDigit && !$0.isUppercase || $0.isNumber }) else {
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
    private var buffer = Data()
    private let signal = DispatchSemaphore(value: 0)

    func read(max: Int) -> Data? {
        while true {
            lock.lock()
            if !buffer.isEmpty {
                let count = Swift.min(max, buffer.count)
                let chunk = Data(buffer.prefix(count))
                buffer.removeFirst(count)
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
        buffer += data
        lock.unlock()
        signal.signal()
        return true
    }

    func close() {
        signal.signal()
    }
}

/// 代理管理窗口：SwiftUI 承载于 AppKit 窗口，参考 ChatGPT 的深色
/// 卡片风格（侧栏 + 留白 + 圆角卡片 + 状态点）。
@MainActor
final class ProxyWindow: NSObject, NSWindowDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
    private let controller = ProxyController()

    override init() {
        super.init()
        window.title = "网络代理"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()
        let hosting = NSHostingView(rootView: ProxyView(controller: controller))
        hosting.autoresizingMask = [.width, .height]
        hosting.frame = window.contentView!.bounds
        window.contentView!.addSubview(hosting)
    }

    func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    /// 关闭窗口即停止代理（R06 语义：不留后台）。
    func windowWillClose(_ notification: Notification) { controller.stop() }
}

/// 代理主界面：左侧设备侧栏 + 右侧状态卡片与控制。
private struct ProxyView: View {
    @ObservedObject var controller: ProxyController

    private let background = Color(red: 0.09, green: 0.09, blue: 0.10)
    private let sidebar = Color(red: 0.13, green: 0.13, blue: 0.14)
    private let card = Color(red: 0.16, green: 0.16, blue: 0.17)
    private let field = Color(red: 0.12, green: 0.12, blue: 0.13)
    private let accent = Color(red: 0.18, green: 0.78, blue: 0.45)

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                Text("设备")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.55))
                    .padding(.top, 24)
                    .padding(.horizontal, 18)
                DeviceRow(name: controller.mode == .demo ? "本机演示" : "已配置设备",
                          detail: controller.mode == .demo ? "内存回显后端"
                              : (controller.deviceID?.prefix(16).appending("…") ?? "待输入密钥"),
                          selected: true)
                Spacer()
                Text("仅本机 127.0.0.1 入口\n不修改系统代理设置\n关闭窗口即停止")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.35))
                    .padding(18)
            }
            .frame(width: 210)
            .background(sidebar)
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("网络代理")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Picker("模式", selection: $controller.mode) {
                        ForEach(ProxyMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }
                .padding(.top, 24)
                HStack(spacing: 14) {
                    Circle()
                        .fill(controller.running ? accent : Color(red: 0.55, green: 0.28, blue: 0.28))
                        .frame(width: 10, height: 10)
                    Text(controller.statusText)
                        .font(.system(size: 15))
                        .foregroundColor(.white.opacity(0.85))
                    Spacer()
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14).fill(card))
                if controller.mode == .cloudflare {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("中继 \(controller.relayEndpoint) · 设备密钥（64 位十六进制）")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.45))
                        HStack(spacing: 10) {
                            SecureField("设备密钥", text: $controller.keyHex)
                                .font(.system(size: 12, design: .monospaced))
                                .textFieldStyle(PlainTextFieldStyle())
                                .foregroundColor(.white.opacity(0.9))
                                .padding(.horizontal, 10)
                                .frame(height: 32)
                                .background(RoundedRectangle(cornerRadius: 8).fill(field))
                            Button {
                                controller.registerDevice()
                            } label: {
                                Text("注册指纹")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(SecondaryButtonStyle())
                            .disabled(controller.deviceID == nil)
                            if let deviceID = controller.deviceID {
                                Text("设备 \(deviceID.prefix(12))…")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.4))
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14).fill(card))
                }
                HStack(spacing: 16) {
                    MetricCard(title: "监听地址", value: controller.running ? "127.0.0.1:\(controller.listenPort)" : "—")
                    MetricCard(title: "协议", value: "SOCKS5 · HTTP")
                    MetricCard(title: "链路", value: controller.mode == .demo ? "本地演示" : "\(RelayConfig.wsHost)\(RelayConfig.wsPath)")
                }
                HStack {
                    Button {
                        controller.toggle()
                    } label: {
                        Text(controller.running ? "停止代理" : "启动代理")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 160, height: 36)
                    }
                    .buttonStyle(PillButtonStyle(active: controller.running))
                    .disabled(!controller.canStart && !controller.running)
                    Text(controller.running
                         ? "curl -x socks5h://127.0.0.1:\(controller.listenPort) …"
                         : "启动后本机应用可经此入口访问所选设备网络")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.4))
                }
                LogCard(lines: controller.logLines)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .background(background)
        .frame(minWidth: 700, minHeight: 480)
    }
}

private struct DeviceRow: View {
    let name: String
    let detail: String
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(red: 0.22, green: 0.22, blue: 0.24))
                .frame(width: 30, height: 30)
                .overlay(Text(String(name.prefix(1))).font(.system(size: 13, weight: .medium)).foregroundColor(.white.opacity(0.7)))
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .medium)).foregroundColor(.white.opacity(0.9))
                Text(detail).font(.system(size: 11)).foregroundColor(.white.opacity(0.4))
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Color.white.opacity(0.06) : .clear))
        .padding(.horizontal, 10)
    }
}

private struct MetricCard: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 11)).foregroundColor(.white.opacity(0.45))
            Text(value).font(.system(size: 14, weight: .medium)).foregroundColor(.white.opacity(0.9))
                .lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.16, green: 0.16, blue: 0.17)))
    }
}

private struct LogCard: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(lines.suffix(60).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.white.opacity(0.55))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
                .padding(14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.12, green: 0.12, blue: 0.13)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.06)))
    }
}

private struct PillButtonStyle: ButtonStyle {
    let active: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(.white)
            .background(
                Capsule().fill(active
                    ? Color(red: 0.55, green: 0.28, blue: 0.28)
                    : Color(red: 0.18, green: 0.78, blue: 0.45))
            )
            .opacity(configuration.isPressed ? 0.85 : 1)
            .clipShape(Capsule())
    }
}

private struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(.white.opacity(0.85))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .clipShape(Capsule())
    }
}
