import Foundation
import Network

/// 中继套接字（Network.framework）：支持明文（本机回环联调）与 TLS
/// （真实 Cloudflare wss）。对外提供与 TCPConnection 一致的阻塞式
/// read/write/close 语义，供 RelayClient 复用同一套握手与帧逻辑。
/// TLS 证书按系统信任链严格校验，不做任何跳过。
final class RelaySocket {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "nps.relay.socket")
    private let lock = NSLock()
    private var buffer = Data()
    private var closed = false
    private let signal = DispatchSemaphore(value: 0)
    private let readyLock = NSLock()
    private let readySignal = DispatchSemaphore(value: 0)
    private var ready = false
    private var startupError: String?

    /// 连接 host:port；tls 为 true 时按 TLS（SNI=host）连接。
    init(host: String, port: UInt16, tls: Bool) throws {
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
            throw CocoaError(.fileReadUnknown)
        }
        let parameters: NWParameters = tls
            ? NWParameters(tls: NWProtocolTLS.Options())
            : NWParameters.tcp
        connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: parameters)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.markReady(nil)
            case .failed(let error):
                self.markReady("连接失败：\(error.localizedDescription)")
            case .cancelled:
                self.markReady("连接已取消")
            case .waiting(let error):
                self.markReady("等待网络失败：\(error.localizedDescription)")
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveLoop()
        guard readySignal.wait(timeout: .now() + 10) == .success else {
            connection.cancel()
            throw CocoaError(.fileReadUnknown)
        }
        readyLock.lock()
        let error = startupError
        readyLock.unlock()
        if let error { throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: error]) }
    }

    /// 读取至多 max 字节；nil 表示关闭、失败或超时。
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
            let finished = closed
            lock.unlock()
            if finished { return nil }
            guard signal.wait(timeout: .now() + 16) == .success else { return nil }
        }
    }

    /// 尽力写完全部字节；失败返回 false。
    @discardableResult
    func write(_ data: Data) -> Bool {
        guard !data.isEmpty else { return true }
        let done = DispatchSemaphore(value: 0)
        var success = false
        connection.send(content: data, completion: .contentProcessed { error in
            success = (error == nil)
            done.signal()
        })
        guard done.wait(timeout: .now() + 10) == .success else { return false }
        return success
    }

    /// 关闭连接（幂等）。
    func close() {
        lock.lock()
        let already = closed
        closed = true
        lock.unlock()
        if !already { connection.cancel() }
        signal.signal()
    }

    private func receiveLoop() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.lock.lock()
                self.buffer += data
                self.lock.unlock()
                self.signal.signal()
            }
            if isComplete || error != nil {
                self.close()
                return
            }
            self.receiveLoop()
        }
    }

    private func markReady(_ error: String?) {
        readyLock.lock()
        if !ready {
            ready = true
            startupError = error
        }
        readyLock.unlock()
        readySignal.signal()
    }
}
