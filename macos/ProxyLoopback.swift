import Foundation
import Darwin

/// 隧道连接抽象：与后端通信的双向字节流，语义与 TCPConnection 一致
/// （阻塞 read、尽力 write、幂等 close）。M2 的假后端与 M5 的 relay
/// 虚拟流都实现本协议，代理入口层不感知差异。
protocol TunnelConnection: AnyObject {
    /// 仅由执行 read 的线程查询，超时与正常 EOF 分开记录。
    var readTimedOut: Bool { get }
    /// 读取至多 max 字节；nil 表示关闭、错误或超时。
    func read(max: Int) -> Data?
    /// 尽力写完全部字节；失败返回 false。
    @discardableResult
    func write(_ data: Data) -> Bool
    /// 主动关闭（幂等）。
    func close()
}

extension TunnelConnection {
    var readTimedOut: Bool { false }
}

enum ProxyReadTimeout {
    case local, remote
    var message: String {
        switch self {
        case .local: return "本机应用读取超时，已关闭该连接。"
        case .remote: return "等待中继数据超时，已关闭该连接。"
        }
    }
}

/// 阻塞式 TCP 连接封装：设置读写超时与 SO_NOSIGPIPE，供客户端侧、
/// 假后端侧与测试客户端共用。read 返回 nil 表示对端关闭、出错或超时。
final class TCPConnection: TunnelConnection {
    fileprivate let fd: Int32
    private(set) var readTimedOut = false

    /// 连接本机回环端口；连接失败抛错。
    init(port: UInt16) throws {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        var value: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &value, socklen_t(MemoryLayout<Int32>.size))
        setTimeout(seconds: 10)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else {
            throw CocoaError(.fileReadUnknown)
        }
    }

    /// 包装已接受的描述符（服务器侧与测试客户端侧使用）。
    init(fd: Int32) {
        self.fd = fd
        var value: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &value, socklen_t(MemoryLayout<Int32>.size))
        setTimeout(seconds: 10)
    }

    deinit { Darwin.close(fd) }

    /// 读取至多 max 字节；nil 表示关闭、错误或超时。
    func read(max: Int = 64 * 1024) -> Data? {
        var chunk = [UInt8](repeating: 0, count: max)
        let received = recv(fd, &chunk, max, 0)
        readTimedOut = received < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == ETIMEDOUT)
        guard received > 0 else { return nil }
        return Data(chunk[0..<received])
    }

    /// 尽力写完全部字节；失败返回 false。
    @discardableResult
    func write(_ data: Data) -> Bool {
        var sent = 0
        while sent < data.count {
            let written = data.withUnsafeBytes { raw in
                send(fd, raw.baseAddress!.advanced(by: sent), data.count - sent, 0)
            }
            if written <= 0 { return false }
            sent += written
        }
        return true
    }

    /// 唤醒两侧阻塞的读写。持有者全部释放后再关闭 fd，避免并发读写误用重分配的 fd。
    func close() {
        shutdown(fd, SHUT_RDWR)
    }

    private func setTimeout(seconds: Int) {
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }
}

/// LoopbackProxy 固定端口绑定失败（R13B）：端口已被占用。不自动改用
/// 其他端口，由调用方决定后续处理。
enum LoopbackProxyError: Error, LocalizedError {
    case portInUse(UInt16)

    var errorDescription: String? {
        switch self {
        case .portInUse(let port):
            return "回环端口 \(port) 已被占用，无法绑定本机代理监听。"
        }
    }
}

/// R12J：代理请求结果（内存请求日志用，不落盘、不含载荷与凭据）。
enum ProxyRequestOutcome: String, Equatable {
    case established = "建立"
    case refused = "拒绝"
    case authFailed = "认证失败"
}

/// M2 本机回环代理入口：仅监听 127.0.0.1，为每个客户端连接运行
/// ProxySession；握手得到目标后向工厂请求隧道后端（本验收用回环
/// 假后端，忽略目标内容），随后双向转发。隧道工厂在 M5 换成 relay
/// 客户端。本类不含任何非回环网络访问。R13B：构造器可指定固定端口
/// （0 仍为系统随机分配）。R12J：stop 在锁内显式关闭监听 fd（停止后
/// 立即可同端口重建）；可选凭据与请求上报回调供认证与日志使用。
final class LoopbackProxy {
    /// 隧道后端工厂：返回与目标通信的连接；nil 表示后端不可用。
    typealias BackendFactory = (ProxyHandshake.Target) -> TunnelConnection?
    /// R12J：代理凭据（用户名/密码；两者均空即无鉴权）。
    typealias Credentials = (user: String, password: String)
    /// R12J：请求上报回调（SOCKS5 认证失败时尚未解析目标，target 为 nil）。
    typealias RequestReport = (ProxyHandshake.Target?, ProxyRequestOutcome) -> Void

    let port: UInt16
    private let listener: DispatchSourceRead
    private let listenFD: Int32
    private let lifecycle = NSLock()
    private var stopped = false
    /// 监听 fd 已显式关闭标志（stop/deinit 幂等防双关）。
    private var fdClosed = false
    private var clients: [Int32: TCPConnection] = [:]
    private let backend: BackendFactory
    private let credentials: Credentials?
    private let onTimeout: (ProxyReadTimeout) -> Void
    private let onRequest: RequestReport
    private let acceptQueue = DispatchQueue(label: "nps.loopback.proxy")

    /// 绑定 127.0.0.1 并开始接受连接。port 为 0 时由系统随机分配端口；
    /// 非零时精确绑定该端口，端口已被占用时抛 LoopbackProxyError.portInUse
    /// （报错含端口号），不自动更换端口。R12J：credentials 配置后 SOCKS5 走
    /// RFC1929 子协商、HTTP CONNECT 校验 Proxy-Authorization Basic；onRequest
    /// 在建立隧道成功/失败与认证失败处上报（用于内存请求日志）。
    init(port requested: UInt16 = 0, credentials: Credentials? = nil,
         onTimeout: @escaping (ProxyReadTimeout) -> Void = { _ in },
         onRequest: @escaping RequestReport = { _, _ in },
         backend: @escaping BackendFactory) throws {
        self.backend = backend
        self.credentials = credentials
        self.onTimeout = onTimeout
        self.onRequest = onRequest
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        var value: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &value, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = requested == 0 ? 0 : requested.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 16) == 0 else {
            let reason = errno
            Darwin.close(fd)
            if requested != 0, reason == EADDRINUSE {
                throw LoopbackProxyError.portInUse(requested)
            }
            throw CocoaError(.fileReadUnknown)
        }
        var accepted = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &accepted) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        let assignedPort = named == 0 ? UInt16(bigEndian: accepted.sin_port) : 0
        guard assignedPort != 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
            Darwin.close(fd)
            throw CocoaError(.fileReadUnknown)
        }
        port = assignedPort
        listenFD = fd
        listener = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        listener.setEventHandler { [weak self] in self?.acceptClient(fd) }
        // R12J：监听 fd 由 stop() 在锁内显式关闭，cancel 处理器不再触碰 fd。
        listener.setCancelHandler { }
        listener.resume()
    }

    deinit { stop() }

    /// 同时停止监听和已建立的本机连接。幂等；R12J：在锁内显式关闭监听
    /// fd（fdClosed 防止 deinit/stop 双关），停止后可立即同端口重建监听。
    func stop() {
        lifecycle.lock()
        guard !stopped else { lifecycle.unlock(); return }
        stopped = true
        let active = clients
        clients.removeAll()
        if !fdClosed {
            fdClosed = true
            Darwin.close(listenFD)
        }
        lifecycle.unlock()
        listener.cancel()
        for client in active.values { client.close() }
    }

    private func acceptClient(_ fd: Int32) {
        let clientFD = accept(fd, nil, nil)
        guard clientFD >= 0 else { return }
        guard fcntl(clientFD, F_SETFL, 0) == 0 else { Darwin.close(clientFD); return }
        let client = TCPConnection(fd: clientFD)
        lifecycle.lock()
        defer { lifecycle.unlock() }
        guard !stopped else { return }
        clients[clientFD] = client
        // R12J：弱引用避免 serve 闭包延长代理生命周期（引用环排查）。
        DispatchQueue.global().async { [weak self] in
            guard let self else { client.close(); return }
            self.serve(client: client)
            self.lifecycle.lock()
            self.clients.removeValue(forKey: clientFD)
            self.lifecycle.unlock()
        }
    }

    private func serve(client: TCPConnection) {
        let session = ProxySession(credentials: credentials)
        var backendConnection: TunnelConnection?
        while let chunk = client.read() {
            let steps = session.ingest(chunk)
            var failed = false
            var index = 0
            while index < steps.count {
                let step = steps[index]
                switch step {
                case .write(let data):
                    guard client.write(data) else { failed = true; break }
                    // 后端可能立即推送数据，务必先写完本机握手应答。
                    if let connection = backendConnection {
                        startReturnPump(from: connection, to: client)
                    }
                case .connect(let target):
                    guard let connection = backend(target) else {
                        // 成功应答尚未发出；跳过待发步骤并改发对应协议的失败应答。
                        var httpFailure = false
                        if index + 1 < steps.count, case .write(let pending) = steps[index + 1],
                           pending == ProxyHandshake.httpSuccessReply() {
                            httpFailure = true
                            index += 1
                        } else if index + 1 < steps.count, case .relay = steps[index + 1] {
                            // R12N：绝对 URI 转发流（connect 后首步为 relay）也是 HTTP 会话。
                            httpFailure = true
                        }
                        client.write(httpFailure ? ProxyHandshake.httpFailureReply()
                                                 : ProxyHandshake.socks5FailureReply())
                        onRequest(target, .refused)
                        failed = true
                        break
                    }
                    backendConnection = connection
                    onRequest(target, .established)
                case .relay(let data):
                    guard backendConnection?.write(data) == true else { failed = true; break }
                case .rejected(let error):
                    if case .proxyUnauthorized = error { onRequest(nil, .authFailed) }
                    failed = true
                }
                index += 1
                if failed { break }
            }
            if failed { break }
        }
        if client.readTimedOut { onTimeout(.local) }
        client.close()
        backendConnection?.close()
    }

    /// 后端 → 客户端回程转发线程；后端关闭后断开客户端。
    private func startReturnPump(from backend: TunnelConnection, to client: TCPConnection) {
        DispatchQueue.global().async { [onTimeout] in
            while let chunk = backend.read(max: 64 * 1024) {
                guard client.write(chunk) else { break }
            }
            if backend.readTimedOut { onTimeout(.remote) }
            backend.close()
            client.close()
        }
    }
}
