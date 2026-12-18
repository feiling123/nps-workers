import Foundation
import CryptoKit
import CommonCrypto

/// relay-v1 mac 侧客户端错误。
enum RelayClientError: Error, Equatable, LocalizedError {
    case badMaterial
    case upgradeFailed(String)
    case handshakeTimeout
    case incompatible
    case denied
    case npcUnavailable
    case capacity

    var errorDescription: String? {
        switch self {
        case .badMaterial: return "中继参数非法：密钥应为 32 字节，device_id 为 32 位小写十六进制。"
        case .upgradeFailed(let detail): return "中继 WebSocket 升级失败：\(detail)"
        case .handshakeTimeout: return "中继握手超时。"
        case .incompatible: return "中继协议版本不兼容，已拒绝连接。请核对三端版本。"
        case .denied: return "中继握手被拒绝：指纹校验未通过。"
        case .capacity: return "此设备的两条 Mac 连接已被占用，请先停止其中一条。"
        case .npcUnavailable: return "设备离线或中继未确认设备在线，请检查 NPC 与中继版本。"
        }
    }
}

/// 防止旧版本忽略新消息的语义。版本检查不替代设备认证。
struct RelayHandshakeGate {
    static let version = "nps/2"
    private var expected: String? = "challenge"

    mutating func check(_ type: String, _ fields: [String: Any]) throws {
        if type == "denied" {
            throw fields["reason"] as? String == "incompatible"
                ? RelayClientError.incompatible : RelayClientError.denied
        }
        guard fields["protocol"] as? String == Self.version else { throw RelayClientError.incompatible }
        guard type == expected else { throw RelayClientError.denied }
        expected = type == "challenge" ? "welcome" : nil
    }
}

enum RelayTermination {
    case disconnected, revoked, idle, limit, readTimeout

    init(closePayload: Data) {
        switch Array(closePayload.prefix(2)) {
        case [0x0f, 0xa3]: self = .revoked  // 4003
        case [0x0f, 0xa0]: self = .idle     // 4000
        default: self = .disconnected
        }
    }

    var message: String {
        switch self {
        case .revoked: return "设备授权已撤销或密钥已轮换，旧密钥已清除。"
        case .idle: return "中继已因空闲超时关闭。请核对设备状态后手动启动。"
        case .readTimeout: return "等待中继响应超时，已停止监听。请核对设备状态后手动启动。"
        case .limit: return "中继接收数据超过安全上限，已停止监听。"
        case .disconnected: return "中继已断开，监听已停止。请核对设备状态后手动启动。"
        }
    }
}

/// 只统计尚未读取的字节。共用预算可防止许多小流分别占满单流额度。
final class RelayReceiveBudget {
    private let lock = NSLock()
    private var available: Int
    init(bytes: Int = 8 << 20) { available = bytes }

    func reserve(_ bytes: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard bytes >= 0, bytes <= available else { return false }
        available -= bytes
        return true
    }

    func release(_ bytes: Int) {
        lock.lock()
        available += bytes
        lock.unlock()
    }
}

/// 调用方持有流锁。超限立即丢弃整个积压，禁止向调用方交付残缺的内容。
final class RelayInbox {
    static let maximum = 1 << 20
    private let budget: RelayReceiveBudget
    private var pending = Data()
    init(budget: RelayReceiveBudget) { self.budget = budget }
    deinit { budget.release(pending.count) }

    func append(_ data: Data) -> Bool {
        guard data.count <= Self.maximum - pending.count, budget.reserve(data.count) else {
            budget.release(pending.count)
            pending = Data()
            return false
        }
        pending += data
        return true
    }

    func take(_ maximum: Int) -> Data? {
        guard !pending.isEmpty else { return nil }
        let chunk = Data(pending.prefix(maximum))
        pending.removeFirst(chunk.count)
        budget.release(chunk.count)
        return chunk
    }
}

/// relay-v1 帧编解码：与 cloud/relay/frames.mjs、npc/relay/frame.go 逐字节一致。
/// 布局 [streamID u32 大端][flags u8][length u16 大端][payload ≤ 64KiB]，
/// 每帧恰好一个标志；心跳帧 streamID 为 0 且无 payload。
enum RelayFrame {
    static let flagData: UInt8 = 0x01
    static let flagOpen: UInt8 = 0x02
    static let flagClose: UInt8 = 0x04
    static let flagReset: UInt8 = 0x08
    static let flagHeartbeat: UInt8 = 0x10
    static let flagAck: UInt8 = 0x20
    static let maxPayload = 0xFFFF

    static func singleFlag(_ flags: UInt8) -> Bool {
        flags != 0 && flags & (flags - 1) == 0 && flags <= flagAck
    }

    static func encode(streamID: UInt32, flags: UInt8, payload: Data) -> Data? {
        guard singleFlag(flags), payload.count <= maxPayload else { return nil }
        if flags == flagHeartbeat {
            guard streamID == 0, payload.isEmpty else { return nil }
        } else if streamID == 0 {
            return nil
        }
        var frame = Data()
        frame.append(UInt8(streamID >> 24 & 0xFF))
        frame.append(UInt8(streamID >> 16 & 0xFF))
        frame.append(UInt8(streamID >> 8 & 0xFF))
        frame.append(UInt8(streamID & 0xFF))
        frame.append(flags)
        frame.append(UInt8(payload.count >> 8 & 0xFF))
        frame.append(UInt8(payload.count & 0xFF))
        frame.append(payload)
        return frame
    }

    /// 解码一条完整帧（不足或非法返回 nil）。
    static func decode(_ message: Data) -> (streamID: UInt32, flags: UInt8, payload: Data)? {
        guard message.count >= 7 else { return nil }
        let streamID = UInt32(message[0]) << 24 | UInt32(message[1]) << 16
            | UInt32(message[2]) << 8 | UInt32(message[3])
        let flags = message[4]
        let length = Int(message[5]) << 8 | Int(message[6])
        guard singleFlag(flags), message.count == 7 + length else { return nil }
        if flags == flagHeartbeat {
            guard streamID == 0, length == 0 else { return nil }
        } else if streamID == 0 {
            return nil
        }
        return (streamID, flags, message.suffix(from: 7))
    }
}

/// relay-v1 mac 侧客户端：连接中继（本地 Miniflare 明文 ws 或真实 Cloudflare
/// wss），完成 RFC6455 升级与 JSON 挑战应答（HMAC-SHA256 以 SHA256(设备密钥)
/// 全 32 字节为钥，即注册指纹），随后按帧收发并维护虚拟流。WS 请求路径为
/// <path>/<device_id>/mac：path 默认 /relay，由 build.sh 经 RELAY_WS_URL 编译期注入。
/// R12G：OPEN 帧载荷携带 `host:port` 目标（openStream(target:)），由 NPC
/// 按流拨号，不再依赖固定 -target。心跳 5 秒；不持久化。
final class RelayClient {
    private static let debugEnabled = ProcessInfo.processInfo.environment["RELAY_DEBUG"] == "1"
    private static func debug(_ message: String) {
        if debugEnabled { FileHandle.standardError.write(Data(("[relay] \(message)\n").utf8)) }
    }
    private let socket: RelaySocket
    private let host: String
    private let relayPath: String
    private let deviceID: String
    private let fingerprint: Data
    private let writerQueue = DispatchQueue(label: "nps.relay.writer")
    private static let maximumStreams = 128
    private let streamsLock = NSLock()
    private var streams: [UInt32: RelayStream] = [:]
    fileprivate let receiveBudget = RelayReceiveBudget()
    private var nextStreamID: UInt32 = 1
    private let authSemaphore = DispatchSemaphore(value: 0)
    private let stateLock = NSLock()
    private var authed = false
    private var alive = true
    private var npcOnline = false
    private var closeHandler: ((RelayTermination) -> Void)?
    private var termination = RelayTermination.disconnected
    private var gate = RelayHandshakeGate()
    private var handshakeError = RelayClientError.denied
    private var heartbeatTimer: DispatchSourceTimer?

    /// 连接中继并完成升级与握手；失败即抛错并关闭连接。
    /// host 为 "127.0.0.1" 时走明文（本地 Miniflare）；真实 Cloudflare
    /// 用域名并置 tls = true（wss）。path 为中继族前缀（默认 /relay，
    /// 尾斜杠容忍并去除），WS 请求路径为 <path>/<device_id>/mac。
    init(host: String, port: UInt16, tls: Bool, deviceID: String, key: Data, path: String = "/relay") throws {
        guard key.count == 32,
              deviceID.utf8.count == 32,
              deviceID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw RelayClientError.badMaterial
        }
        var normalizedPath = path
        if !normalizedPath.hasPrefix("/") { normalizedPath = "/" + normalizedPath }
        while normalizedPath.count > 1 && normalizedPath.hasSuffix("/") { normalizedPath = String(normalizedPath.dropLast()) }
        self.relayPath = normalizedPath
        self.deviceID = deviceID
        self.host = host
        self.fingerprint = Data(SHA256.hash(data: key))
        socket = try RelaySocket(host: host, port: port, tls: tls)
        do {
            let leftover = try performUpgrade(path: "\(relayPath)/\(deviceID)/mac")
            DispatchQueue.global().async { self.wsReadLoop(pending: leftover) }
            guard authSemaphore.wait(timeout: .now() + 5) == .success else {
                close()
                throw RelayClientError.handshakeTimeout
            }
            stateLock.lock()
            let authedNow = authed && alive
            let online = npcOnline
            let failure = handshakeError
            stateLock.unlock()
            guard authedNow else {
                close()
                throw failure
            }
            guard online else {
                close()
                throw RelayClientError.npcUnavailable
            }
            startHeartbeat()
        } catch {
            socket.close()
            throw error
        }
    }

    var device: String { deviceID }

    /// 注册与断线可能同时发生。回调始终在锁外运行。
    func setCloseHandler(_ handler: @escaping (RelayTermination) -> Void) {
        stateLock.lock()
        let disconnected = !alive
        let reason = termination
        if !disconnected { closeHandler = handler }
        stateLock.unlock()
        if disconnected { handler(reason) }
    }

    /// R12G：OPEN 载荷目标编码 `host:port`（UTF-8）。host 含“:”（IPv6）
    /// 且未带方括号时补上方括号；DNS 主机名与 IPv6 十六进制归一小写；
    /// host 为空或编码后载荷为空视为非法，返回 nil。
    static func openPayload(for target: ProxyHandshake.Target) -> Data? {
        switch target {
        case .tcp(let rawHost, let port):
            guard !rawHost.isEmpty else { return nil }
            let host = (rawHost.contains(":") && !rawHost.hasPrefix("["))
                ? "[\(rawHost)]" : rawHost
            let payload = Data("\(host.lowercased()):\(port)".utf8)
            return payload.isEmpty ? nil : payload
        }
    }

    /// R12G：按目标开流。OPEN 帧载荷携带 `host:port`，由 NPC 按流拨号；
    /// NPC 连接目标成功后才会确认（ACK），RESET、断线或超时均返回失败。
    func openStream(target: ProxyHandshake.Target) -> RelayStream? {
        guard let payload = Self.openPayload(for: target) else { return nil }
        streamsLock.lock()
        guard nextStreamID != 0, streams.count < Self.maximumStreams else { streamsLock.unlock(); return nil }
        let streamID = nextStreamID
        nextStreamID &+= 1
        let stream = RelayStream(client: self, streamID: streamID)
        streams[streamID] = stream
        streamsLock.unlock()
        guard sendFrame(streamID: streamID, flags: RelayFrame.flagOpen, payload: payload),
              stream.waitForAck() else {
            stream.close()
            return nil
        }
        return stream
    }

    /// 分帧写出流数据；链路失效返回 false。
    func sendStreamData(_ streamID: UInt32, _ data: Data) -> Bool {
        if data.isEmpty { return sendFrame(streamID: streamID, flags: RelayFrame.flagData, payload: Data()) }
        var start = data.startIndex
        while start < data.endIndex {
            let end = data.index(start, offsetBy: RelayFrame.maxPayload, limitedBy: data.endIndex) ?? data.endIndex
            guard sendFrame(streamID: streamID, flags: RelayFrame.flagData,
                            payload: data[start..<end]) else { return false }
            start = end
        }
        return true
    }

    /// 优雅关闭一条流。
    func closeStream(_ streamID: UInt32) {
        _ = sendFrame(streamID: streamID, flags: RelayFrame.flagClose, payload: Data())
        finishStream(streamID)
    }

    /// 关闭整条链路并结束全部流。
    func close(reason: RelayTermination = .disconnected) {
        stateLock.lock()
        guard alive else { stateLock.unlock(); return }
        alive = false
        termination = reason
        let notify = closeHandler
        closeHandler = nil
        let timer = heartbeatTimer
        heartbeatTimer = nil
        stateLock.unlock()
        authSemaphore.signal()
        timer?.cancel()
        socket.close()
        streamsLock.lock()
        let current = streams
        streams.removeAll()
        streamsLock.unlock()
        for stream in current.values { stream.finish() }
        notify?(reason)
    }

    // MARK: WebSocket 传输

    /// SHA-1 摘要（仅用于 WS 升级握手校验，非安全用途）。
    private func sha1(_ data: Data) -> Data {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        _ = data.withUnsafeBytes { raw in
            CC_SHA1(raw.baseAddress, CC_LONG(data.count), &digest)
        }
        return Data(digest)
    }

    private func performUpgrade(path: String) throws -> Data {
        let nonce = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        let encodedKey = nonce.base64EncodedString()
        let request = "GET \(path) HTTP/1.1\r\n"
            + "Host: \(host)\r\n"
            + "Upgrade: websocket\r\n"
            + "Connection: Upgrade\r\n"
            + "Sec-WebSocket-Key: \(encodedKey)\r\n"
            + "Sec-WebSocket-Version: 13\r\n\r\n"
        guard socket.write(Data(request.utf8)) else {
            throw RelayClientError.upgradeFailed("请求发送失败")
        }
        var head = Data()
        while let chunk = socket.read(max: 4096) {
            head += chunk
            guard head.count <= 64 * 1024 else {
                throw RelayClientError.upgradeFailed("响应头超过安全上限")
            }
            if let range = head.range(of: Data("\r\n\r\n".utf8)) {
                let text = String(decoding: head[..<range.lowerBound], as: UTF8.self)
                Self.debug("升级应答：\(text.prefix(120))")
                Self.debug("升级残留字节：\(head.count - range.upperBound)")
                let lines = text.components(separatedBy: "\r\n")
                let status = lines.first ?? ""
                if status.contains(" 409 ") { throw RelayClientError.capacity }
                guard status.contains(" 101 ") else {
                    throw RelayClientError.upgradeFailed("状态非 101：\(status)")
                }
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    guard let separator = line.firstIndex(of: ":") else { continue }
                    headers[String(line[..<separator]).lowercased()] =
                        String(line[line.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
                }
                let digest = sha1(Data((encodedKey + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
                guard headers["sec-websocket-accept"] == digest.base64EncodedString() else {
                    throw RelayClientError.upgradeFailed("Sec-WebSocket-Accept 不匹配")
                }
                return Data(head[range.upperBound...])
            }
        }
        throw RelayClientError.upgradeFailed("应答不完整")
    }

    private func wsReadLoop(pending initial: Data) {
        var pending = initial
        var assembled: (opcode: UInt8, data: Data)?
        while true {
            // 先消费已缓冲字节（升级应答后可能已携带首条握手消息）。
            if !consumePending(&pending, &assembled) {
                close()
                return
            }
            stateLock.lock()
            let running = alive
            stateLock.unlock()
            guard running, let chunk = socket.read(max: 64 * 1024) else { break }
            pending += chunk
        }
        close(reason: socket.overflowed ? .limit : socket.readTimedOut ? .readTimeout : .disconnected)
    }

    /// 解析并分发缓冲区内全部完整 WS 帧；返回 false 表示协议非法。
    private func consumePending(_ pending: inout Data, _ assembled: inout (opcode: UInt8, data: Data)?) -> Bool {
        while true {
            guard let parsed = parseServerFrame(pending) else { break }
            switch parsed {
            case .incomplete:
                return true
            case .bad:
                return false
            case .ok(let fin, let opcode, let payload, let consumed):
                pending.removeFirst(consumed)
                if opcode == 0, let current = assembled,
                   payload.count > RelayInbox.maximum - current.data.count {
                    close(reason: .limit)
                    return false
                }
                if fin {
                    if opcode == 0x0, let current = assembled {
                        handleCompleteMessage(opcode: current.opcode, payload: current.data + payload)
                        assembled = nil
                    } else if opcode == 0x0 {
                        return false
                    } else {
                        handleCompleteMessage(opcode: opcode, payload: payload)
                    }
                } else if opcode != 0x0 {
                    assembled = (opcode, payload)
                } else if var current = assembled {
                    current.data += payload
                    assembled = current
                } else {
                    return false
                }
            }
        }
        return true
    }

    private enum Parsed {
        case incomplete
        case bad
        case ok(fin: Bool, opcode: UInt8, payload: Data, consumed: Int)
    }

    /// 解析服务器帧：不得掩码；支持 7/16/64 位长度。
    private func parseServerFrame(_ data: Data) -> Parsed? {
        guard data.count >= 2 else { return .incomplete }
        let first = data[data.startIndex]
        let second = data[data.index(after: data.startIndex)]
        guard second & 0x80 == 0 else { return .bad }
        let fin = first & 0x80 != 0
        let opcode = first & 0x0F
        let length7 = Int(second & 0x7F)
        var offset = 2
        var length = length7
        if length7 == 126 {
            guard data.count >= offset + 2 else { return .incomplete }
            length = Int(data[data.index(data.startIndex, offsetBy: offset)]) << 8
                | Int(data[data.index(data.startIndex, offsetBy: offset + 1)])
            offset += 2
        } else if length7 == 127 {
            guard data.count >= offset + 8 else { return .incomplete }
            length = 0
            for _ in 0..<8 {
                length = length << 8 | Int(data[data.index(data.startIndex, offsetBy: offset)])
                offset += 1
            }
            guard (0...RelayInbox.maximum).contains(length) else { return .bad }
        }
        guard data.count >= offset + length else { return .incomplete }
        let payload = Data(data[data.index(data.startIndex, offsetBy: offset)
            ..< data.index(data.startIndex, offsetBy: offset + length)])
        return .ok(fin: fin, opcode: opcode, payload: payload, consumed: offset + length)
    }

    /// 处理一条完整 WS 消息（二进制中继帧、握手文本、Ping/Close 控制帧）。
    private func handleCompleteMessage(opcode: UInt8, payload: Data) {
        Self.debug("消息 opcode=0x\(String(opcode, radix: 16)) 长度=\(payload.count)")
        switch opcode {
        case 0x1:
            handleText(payload)
        case 0x2:
            guard let frame = RelayFrame.decode(payload) else { close(); return }
            handleRelayFrame(frame)
        case 0x9:
            sendWSMessage(opcode: 0xA, payload: payload)
        case 0xA:
            break
        case 0x8:
            close(reason: RelayTermination(closePayload: payload))
        default:
            close()
        }
    }

    private func handleText(_ payload: Data) {
        stateLock.lock()
        let alreadyAuthed = authed
        stateLock.unlock()
        guard !alreadyAuthed,
              let object = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any],
              let type = object["type"] as? String else { close(); return }
        do {
            try gate.check(type, object)
        } catch {
            stateLock.lock()
            handshakeError = error as? RelayClientError ?? .denied
            stateLock.unlock()
            close()
            return
        }
        switch type {
        case "challenge":
            guard let challenge = (object["challenge"] as? String).flatMap({ Data(base64Encoded: $0) }),
                  challenge.count == 32 else { close(); return }
            let answer = HMAC<SHA256>.authenticationCode(for: challenge, using: SymmetricKey(data: fingerprint))
            let response = ["type": "response", "protocol": RelayHandshakeGate.version,
                            "response": Data(answer).base64EncodedString()]
            if let encoded = try? JSONSerialization.data(withJSONObject: response) {
                sendWSMessage(opcode: 0x1, payload: encoded)
            }
        case "welcome":
            guard let first = object["firstStreamID"] as? UInt32, first > 0 else {
                authSemaphore.signal()
                return
            }
            nextStreamID = first
            stateLock.lock()
            authed = true
            npcOnline = object["npcOnline"] as? Bool == true
            stateLock.unlock()
            authSemaphore.signal()
        default:
            close()
        }
    }

    private func handleRelayFrame(_ frame: (streamID: UInt32, flags: UInt8, payload: Data)) {
        switch frame.flags {
        case RelayFrame.flagHeartbeat:
            break
        case RelayFrame.flagData:
            streamsLock.lock()
            let stream = streams[frame.streamID]
            streamsLock.unlock()
            stream?.incoming(frame.payload)
        case RelayFrame.flagClose, RelayFrame.flagReset:
            finishStream(frame.streamID)
        case RelayFrame.flagAck:
            streamsLock.lock()
            let stream = streams[frame.streamID]
            streamsLock.unlock()
            stream?.acknowledge()
        case RelayFrame.flagOpen:
            break
        default:
            break
        }
    }

    private func finishStream(_ streamID: UInt32) {
        streamsLock.lock()
        let stream = streams.removeValue(forKey: streamID)
        streamsLock.unlock()
        stream?.finish()
    }

    /// 客户端发出的一律掩码；写入经串行队列保证帧完整。
    private func sendWSMessage(opcode: UInt8, payload: Data) {
        writerQueue.sync {
            stateLock.lock()
            let running = alive
            stateLock.unlock()
            guard running else { return }
            var frame = Data([0x80 | opcode])
            let mask = [UInt8](repeating: 0, count: 4).map { _ in UInt8.random(in: 0...255) }
            if payload.count < 126 {
                frame.append(0x80 | UInt8(payload.count))
            } else if payload.count <= 0xFFFF {
                frame.append(0xFE)
                frame.append(UInt8(payload.count >> 8 & 0xFF))
                frame.append(UInt8(payload.count & 0xFF))
            } else {
                frame.append(0xFF)
                for shift in stride(from: 56, through: 0, by: -8) {
                    frame.append(UInt8((payload.count >> shift) & 0xFF))
                }
            }
            frame.append(contentsOf: mask)
            for (index, byte) in payload.enumerated() { frame.append(byte ^ mask[index % 4]) }
            Self.debug("发送 WS 帧：\(frame.count) 字节")
            if !socket.write(frame) { close() }
        }
    }

    @discardableResult
    private func sendFrame(streamID: UInt32, flags: UInt8, payload: Data) -> Bool {
        guard let encoded = RelayFrame.encode(streamID: streamID, flags: flags, payload: payload) else {
            return false
        }
        sendWSMessage(opcode: 0x2, payload: encoded)
        stateLock.lock()
        let running = alive
        stateLock.unlock()
        return running
    }

    private func startHeartbeat() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global())
        timer.schedule(deadline: .now() + 5, repeating: 5)
        timer.setEventHandler { [weak self] in
            self?.sendFrame(streamID: 0, flags: RelayFrame.flagHeartbeat, payload: Data())
        }
        timer.resume()
        stateLock.lock()
        if alive { heartbeatTimer = timer } else { timer.cancel() }
        stateLock.unlock()
    }
}

/// 中继虚拟流：实现 TunnelConnection 的阻塞读写语义。
/// write 分帧经 RelayClient 发 DATA；read 等待对端 DATA；CLOSE/RESET 即终结。
final class RelayStream: TunnelConnection {
    private(set) var readTimedOut = false
    private weak var client: RelayClient?
    let streamID: UInt32
    private let lock = NSLock()
    private let inbox: RelayInbox
    private var closed = false
    private let signal = DispatchSemaphore(value: 0)
    private let ready = DispatchSemaphore(value: 0)
    private var acknowledged = false

    fileprivate func acknowledge() {
        lock.lock()
        acknowledged = true
        lock.unlock()
        ready.signal()
    }

    fileprivate func waitForAck() -> Bool {
        guard ready.wait(timeout: .now() + 7) == .success else { return false }
        lock.lock()
        defer { lock.unlock() }
        return acknowledged && !closed
    }

    init(client: RelayClient, streamID: UInt32) {
        self.client = client
        self.streamID = streamID
        self.inbox = RelayInbox(budget: client.receiveBudget)
    }

    func read(max: Int = 65536) -> Data? {
        readTimedOut = false
        while true {
            lock.lock()
            if let chunk = inbox.take(max) {
                lock.unlock()
                return chunk
            }
            let finished = closed
            lock.unlock()
            if finished { return nil }
            // 等待新数据；多次信号与合并读之间不会错配（等待后重新检查缓冲）。
            guard signal.wait(timeout: .now() + 16) == .success else {
                readTimedOut = true
                return nil
            }
        }
    }

    @discardableResult
    func write(_ data: Data) -> Bool {
        lock.lock()
        let finished = closed
        lock.unlock()
        guard !finished, let client else { return false }
        return client.sendStreamData(streamID, data)
    }

    /// 优雅关闭：发送 CLOSE 并本地终结。
    func close() {
        lock.lock()
        let already = closed
        closed = true
        lock.unlock()
        if !already { client?.closeStream(streamID) }
        signal.signal()
    }

    fileprivate func incoming(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        guard !closed else { lock.unlock(); return }
        let accepted = inbox.append(data)
        if !accepted { closed = true }
        lock.unlock()
        signal.signal()
        if !accepted {
            ready.signal()
            client?.closeStream(streamID)
        }
    }

    fileprivate func finish() {
        lock.lock()
        closed = true
        lock.unlock()
        ready.signal()
        signal.signal()
    }
}
