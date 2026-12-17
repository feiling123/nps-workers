import Foundation
import Darwin

/// 隧道连接抽象：与后端通信的双向字节流，语义与 TCPConnection 一致
/// （阻塞 read、尽力 write、幂等 close）。M2 的假后端与 M5 的 relay
/// 虚拟流都实现本协议，代理入口层不感知差异。
protocol TunnelConnection: AnyObject {
    /// 读取至多 max 字节；nil 表示关闭、错误或超时。
    func read(max: Int) -> Data?
    /// 尽力写完全部字节；失败返回 false。
    @discardableResult
    func write(_ data: Data) -> Bool
    /// 主动关闭（幂等）。
    func close()
}

/// 阻塞式 TCP 连接封装：设置读写超时与 SO_NOSIGPIPE，供客户端侧、
/// 假后端侧与测试客户端共用。read 返回 nil 表示对端关闭、出错或超时。
final class TCPConnection: TunnelConnection {
    fileprivate let fd: Int32
    private let closed = NSLock()
    private var isClosed = false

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
            Darwin.close(fd)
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

    deinit {
        if !isClosed { Darwin.close(fd) }
    }

    /// 读取至多 max 字节；nil 表示关闭、错误或超时。
    func read(max: Int = 64 * 1024) -> Data? {
        var chunk = [UInt8](repeating: 0, count: max)
        let received = recv(fd, &chunk, max, 0)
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

    /// 主动关闭（幂等）。
    func close() {
        closed.lock()
        let already = isClosed
        isClosed = true
        closed.unlock()
        if !already { Darwin.close(fd) }
    }

    private func setTimeout(seconds: Int) {
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }
}

/// M2 本机回环代理入口：仅监听 127.0.0.1，为每个客户端连接运行
/// ProxySession；握手得到目标后向工厂请求隧道后端（本验收用回环
/// 假后端，忽略目标内容），随后双向转发。隧道工厂在 M5 换成 relay
/// 客户端。本类不含任何非回环网络访问。
final class LoopbackProxy {
    /// 隧道后端工厂：返回与目标通信的连接；nil 表示后端不可用。
    typealias BackendFactory = (ProxyHandshake.Target) -> TunnelConnection?

    let port: UInt16
    private var listenFD: Int32 = -1
    private let backend: BackendFactory
    private let acceptQueue = DispatchQueue(label: "nps.loopback.proxy")

    /// 绑定 127.0.0.1 的随机端口并开始接受连接。
    init(backend: @escaping BackendFactory) throws {
        self.backend = backend
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        var value: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &value, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 16) == 0 else {
            Darwin.close(fd)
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
        guard assignedPort != 0 else {
            Darwin.close(fd)
            throw CocoaError(.fileReadUnknown)
        }
        listenFD = fd
        port = assignedPort
        acceptQueue.async { [weak self] in self?.acceptLoop() }
    }

    deinit { stop() }

    /// 停止监听；已建立的连接由各自的读写超时与对端关闭收尾。
    func stop() {
        guard listenFD >= 0 else { return }
        Darwin.close(listenFD)
        listenFD = -1
    }

    private func acceptLoop() {
        while listenFD >= 0 {
            let clientFD = accept(listenFD, nil, nil)
            guard clientFD >= 0 else { return }
            DispatchQueue.global().async { [weak self] in
                guard let self else { Darwin.close(clientFD); return }
                self.serve(client: TCPConnection(fd: clientFD))
            }
        }
    }

    private func serve(client: TCPConnection) {
        let session = ProxySession()
        var backendConnection: TunnelConnection?
        while let chunk = client.read() {
            let steps = session.ingest(chunk)
            var failed = false
            var index = 0
            while index < steps.count {
                let step = steps[index]
                switch step {
                case .write(let data):
                    client.write(data)
                case .connect(let target):
                    guard let connection = backend(target) else {
                        // 成功应答尚未发出；跳过待发步骤并改发对应协议的失败应答。
                        var httpFailure = false
                        if index + 1 < steps.count, case .write(let pending) = steps[index + 1],
                           pending == ProxyHandshake.httpSuccessReply() {
                            httpFailure = true
                            index += 1
                        }
                        client.write(httpFailure ? ProxyHandshake.httpFailureReply()
                                                 : ProxyHandshake.socks5FailureReply())
                        failed = true
                        break
                    }
                    backendConnection = connection
                    startReturnPump(from: connection, to: client)
                case .relay(let data):
                    guard backendConnection?.write(data) == true else { failed = true; break }
                case .rejected:
                    failed = true
                }
                index += 1
                if failed { break }
            }
            if failed { break }
        }
        client.close()
        backendConnection?.close()
    }

    /// 后端 → 客户端回程转发线程；后端关闭后断开客户端。
    private func startReturnPump(from backend: TunnelConnection, to client: TCPConnection) {
        DispatchQueue.global().async {
            while let chunk = backend.read(max: 64 * 1024) {
                guard client.write(chunk) else { break }
            }
            backend.close()
            client.close()
        }
    }
}
