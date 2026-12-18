import Foundation
import Network

/// R13D（BUG-06）：中继接收积压值类型——容量判定与积压数据操作为纯
/// 值语义，可离线测试（调用方负责加锁同步）。已接收未读取数据超过
/// 2 MiB 硬上限即判溢出：清空积压、置关闭标记，读取端随后得到 nil。
struct RelayReceiveBuffer {
    /// 已接收未读取积压的硬上限（2 MiB）。
    static let limit = 2 * 1024 * 1024

    private(set) var data = Data()
    private(set) var closed = false
    private(set) var overflowed = false

    /// 追加一段已接收数据。已关闭后拒收；会使积压超过上限时判为溢出：
    /// 清空积压并关闭，返回 false（调用方须立即关闭底层连接并唤醒读取端）。
    @discardableResult
    mutating func append(_ chunk: Data) -> Bool {
        guard !closed else { return false }
        guard !chunk.isEmpty else { return true }
        guard chunk.count <= Self.limit - data.count else {
            overflowed = true
            closed = true
            data.removeAll()
            return false
        }
        data += chunk
        return true
    }

    /// 关闭（幂等）。常规关闭保留未读积压供读取端排空（沿用原语义）。
    mutating func close() {
        closed = true
    }

    /// 读取至多 max 字节；积压为空时返回 nil（是否结束由 closed 判断）。
    mutating func read(max: Int) -> Data? {
        guard !data.isEmpty else { return nil }
        let count = Swift.min(max, data.count)
        let chunk = Data(data.prefix(count))
        data.removeFirst(count)
        return chunk
    }
}

/// 中继套接字（Network.framework）：支持明文（本机回环联调）与 TLS
/// （真实 Cloudflare wss）。对外提供与 TCPConnection 一致的阻塞式
/// read/write/close 语义，供 RelayClient 复用同一套握手与帧逻辑。
/// TLS 证书按系统信任链严格校验，不做任何跳过。R13D（BUG-06）：已
/// 接收未读取积压经 RelayReceiveBuffer 设 2 MiB 硬上限，超限立即
/// 关闭、清空并唤醒读取端；已关闭后拒收。
final class RelaySocket {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "nps.relay.socket")
    private let lock = NSLock()
    /// 接收积压与关闭状态；所有访问都须持有 lock。
    private var backlog = RelayReceiveBuffer()
    var overflowed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return backlog.overflowed
    }
    private(set) var readTimedOut = false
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
        readTimedOut = false
        while true {
            lock.lock()
            if let chunk = backlog.read(max: max) {
                lock.unlock()
                return chunk
            }
            let finished = backlog.closed
            lock.unlock()
            if finished { return nil }
            guard signal.wait(timeout: .now() + 16) == .success else {
                readTimedOut = true
                return nil
            }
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

    /// 关闭连接（幂等）。常规关闭保留未读积压供排空；溢出清空已在
    /// RelayReceiveBuffer.append 内完成。
    func close() {
        lock.lock()
        let already = backlog.closed
        backlog.close()
        lock.unlock()
        if !already { connection.cancel() }
        signal.signal()
    }

    private func receiveLoop() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            let chunk = data ?? Data()
            var accepted = true
            self.lock.lock()
            if !chunk.isEmpty { accepted = self.backlog.append(chunk) }
            let closedNow = self.backlog.closed
            self.lock.unlock()
            if !chunk.isEmpty { self.signal.signal() }
            if !accepted {
                // append 溢出时已设置 closed。此时 close() 会跳过底层取消。
                self.connection.cancel()
                return
            }
            if isComplete || error != nil {
                self.close()
                return
            }
            if closedNow { return } // 已关闭后不再排队新的接收。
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
