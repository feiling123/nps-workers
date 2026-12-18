import Foundation
import Darwin
import CryptoKit

/// M5/M6 端到端测试：全链路
/// 客户端 → LoopbackProxy(SOCKS5/HTTP) → RelayClient(WS/WSS) → 中继
/// （本地 Miniflare 或真实 Cloudflare）→ npc relaydemo(Go) → 回环 echo
/// 假后端，再原路返回。编译需要本文件、ProxyLoopback/ProxySession/
/// ProxyHandshake/RelayClient/RelaySocket。
/// 参数：<host> <port> <tls:0|1> <echoPort> <keyHex> <deviceID> [relayPath]。
/// relayPath 为中继路径前缀（第七参，缺省 /relay，兼容旧六参调用），
/// 须与服务端 RELAY_PATH 一致。仅本机回环与显式指定的中继域名，
/// 不访问其他网络。启动时先用本地明文桩离线断言 WS 升级请求路径
/// （自定义 path、尾斜杠归一、默认 /relay）与 OPEN 载荷目标字节
/// （R12G：SOCKS5/HTTP CONNECT 目标随 OPEN 发送，NPC 按流拨号）。
@main
struct RelayEndToEndTests {
    /// R12F：断言 WS 升级请求行（本地明文桩，仅回环，不触网络）。
    private static func checkUpgradePaths() {
        let device = String(repeating: "b", count: 32)
        let key = Data(repeating: 0x5a, count: 32)
        assertUpgradePath(path: "/relaypath", expected: "/relaypath", device: device, key: key)
        assertUpgradePath(path: "/relaypath/", expected: "/relaypath", device: device, key: key)
        assertUpgradePath(path: nil, expected: "/relay", device: device, key: key)
        print("PASS: relay upgrade request path (custom, trailing slash, default)")
    }

    private static func assertUpgradePath(path: String?, expected: String, device: String, key: Data) {
        do {
            let probe = try RelayPathProbe()
            if let path {
                _ = try? RelayClient(host: "127.0.0.1", port: probe.port, tls: false,
                                     deviceID: device, key: key, path: path)
            } else {
                _ = try? RelayClient(host: "127.0.0.1", port: probe.port, tls: false,
                                     deviceID: device, key: key)
            }
            guard let line = probe.finish(), line == "GET \(expected)/\(device)/mac HTTP/1.1" else {
                print("FAIL: relay upgrade path should be \(expected)/\(device)/mac")
                exit(1)
            }
        } catch {
            print("FAIL: relay path probe could not start")
            exit(1)
        }
    }

    /// R12G：OPEN 目标编码规则（离线）与本地桩载荷字节验证。
    private static func checkOpenTargetEncoding() {
        func encoded(_ host: String, _ port: Int) -> String? {
            RelayClient.openPayload(for: .tcp(host: host, port: port))
                .map { String(decoding: $0, as: UTF8.self) }
        }
        guard encoded("127.0.0.1", 8080) == "127.0.0.1:8080",
              encoded("WWW.Example.COM", 443) == "www.example.com:443",
              encoded("2001:db8::1", 443) == "[2001:db8::1]:443",
              encoded("[::1]", 443) == "[::1]:443",
              encoded("", 80) == nil
        else {
            print("FAIL: OPEN target encoding rules")
            exit(1)
        }
        do {
            let stub = try RelayOpenStub()
            let device = String(repeating: "c", count: 32)
            let key = Data(repeating: 0x3c, count: 32)
            guard let relay = try? RelayClient(host: "127.0.0.1", port: stub.port, tls: false,
                                               deviceID: device, key: key),
                  let stream = relay.openStream(target: .tcp(host: "127.0.0.1", port: 8080)),
                  let captured = stub.capturedOpen,
                  captured.0 == 1,
                  captured.1 == Data("127.0.0.1:8080".utf8) else {
                print("FAIL: OPEN payload bytes through local stub")
                exit(1)
            }
            stream.close()
            relay.close()
            stub.finish()
        } catch {
            print("FAIL: relay open stub could not start")
            exit(1)
        }
        print("PASS: relay open target encoding and payload bytes")
    }

    /// 指定端口的回环 echo 服务器（假后端）。
    final class EchoServer {
        private var listenFD: Int32

        init(port: UInt16) throws {
            listenFD = socket(AF_INET, SOCK_STREAM, 0)
            guard listenFD >= 0 else { throw CocoaError(.fileReadUnknown) }
            var value: Int32 = 1
            setsockopt(listenFD, SOL_SOCKET, SO_REUSEADDR, &value, socklen_t(MemoryLayout<Int32>.size))
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let bound = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard bound == 0, listen(listenFD, 16) == 0 else {
                Darwin.close(listenFD)
                throw CocoaError(.fileReadUnknown)
            }
            DispatchQueue.global().async { [weak self] in
                guard let self else { return }
                while self.listenFD >= 0 {
                    let clientFD = accept(self.listenFD, nil, nil)
                    guard clientFD >= 0 else { return }
                    DispatchQueue.global().async {
                        let connection = TCPConnection(fd: clientFD)
                        while let chunk = connection.read(max: 64 * 1024) { connection.write(chunk) }
                        connection.close()
                    }
                }
            }
        }
    }

    static func main() {
        checkUpgradePaths()
        checkOpenTargetEncoding()
        let arguments = CommandLine.arguments
        guard arguments.count == 7 || arguments.count == 8,
              let port = UInt16(arguments[2]),
              let tlsFlag = Int(arguments[3]), tlsFlag == 0 || tlsFlag == 1,
              let echoPort = UInt16(arguments[4]) else {
            print("用法：relay-e2e <host> <port> <tls:0|1> <echoPort> <keyHex> <deviceID> [relayPath]")
            exit(2)
        }
        let host = arguments[1]
        let tls = tlsFlag == 1
        let keyHex = arguments[5]
        let deviceID = arguments[6]
        var relayPath = "/relay"
        if arguments.count == 8, !arguments[7].isEmpty { relayPath = arguments[7] }
        var key = Data()
        guard keyHex.count == 64 else { print("FAIL: 密钥应为 64 位十六进制"); exit(1) }
        var index = keyHex.startIndex
        while index < keyHex.endIndex {
            let byte = keyHex[index...].prefix(2)
            guard let value = UInt8(byte, radix: 16) else { print("FAIL: 密钥非法"); exit(1) }
            key.append(value)
            index = keyHex.index(index, offsetBy: 2)
        }

        var passed = 0
        var failed = 0
        func check(_ label: String, _ condition: @autoclosure () -> Bool) {
            if condition() { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
        }

        do {
            let echo = try EchoServer(port: echoPort)
            let relay = try RelayClient(host: host, port: port, tls: tls,
                                         deviceID: deviceID, key: key, path: relayPath)
            check("中继握手通过", relay.device == deviceID)
            // R12G：目标随 OPEN 帧发送，由 NPC 按流拨号；此处即回环 echo。
            let proxy = try LoopbackProxy(backend: { target in relay.openStream(target: target) })

            // SOCKS5：握手、建流、数据往返。
            let socksClient = try TCPConnection(port: proxy.port)
            socksClient.write(Data([0x05, 0x01, 0x00]))
            check("SOCKS5 方法应答", socksClient.read(max: 16) == Data([0x05, 0x00]))
            socksClient.write(Data([0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1,
                                    UInt8(echoPort >> 8), UInt8(echoPort & 0xFF)]))
            check("SOCKS5 建流应答", socksClient.read(max: 16)
                  == Data([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]))
            socksClient.write(Data("ping-through-relay".utf8))
            check("SOCKS5 全链路回环", socksClient.read(max: 4096) == Data("ping-through-relay".utf8))
            socksClient.close()

            // HTTP CONNECT：建流与大块数据（跨多个 relay 帧）往返。
            let httpClient = try TCPConnection(port: proxy.port)
            httpClient.write(Data("CONNECT 127.0.0.1:\(echoPort) HTTP/1.1\r\n\r\n".utf8))
            check("HTTP 建立应答", httpClient.read(max: 128) == ProxyHandshake.httpSuccessReply())
            var payload = Data()
            for index in 0..<150_000 { payload.append(UInt8(index % 251)) }
            httpClient.write(payload)
            var received = Data()
            let deadline = Date().addingTimeInterval(20)
            while received.count < payload.count, Date() < deadline {
                if let chunk = httpClient.read(max: 128 * 1024) { received += chunk }
                else { break }
            }
            check("HTTP 150KB 跨帧回环", received == payload)
            httpClient.close()

            _ = echo
            proxy.stop()
            relay.close()
        } catch {
            failed += 1
            print("FAIL: 端到端链路失败：\(error)")
        }

        if failed > 0 { exit(1) }
        print("PASS: relay end to end through miniflare and npc (\(passed) checks)")
    }
}

/// R12F 本地明文中继桩（仅 127.0.0.1）：接受一次连接、读取首个 HTTP 请求
/// 行后关闭，不实现任何应答；用于断言 WS 升级请求路径，不触真实网络。
final class RelayPathProbe {
    private let listenFD: Int32
    private let lock = NSLock()
    private var captured: String?
    private let finished = DispatchSemaphore(value: 0)
    let port: UInt16

    init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        listenFD = fd
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 1) == 0 else {
            Darwin.close(fd)
            throw CocoaError(.fileReadUnknown)
        }
        var local = sockaddr_in()
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &local) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) }
        }
        port = UInt16(bigEndian: local.sin_port)
        DispatchQueue.global().async { [weak self] in
            guard let self else { return }
            defer { self.finished.signal() }
            let client = accept(self.listenFD, nil, nil)
            guard client >= 0 else { return }
            defer { Darwin.close(client) }
            var head = Data()
            var chunk = [UInt8](repeating: 0, count: 4096)
            while head.range(of: Data("\r\n\r\n".utf8)) == nil {
                let count = recv(client, &chunk, chunk.count, 0)
                guard count > 0 else { return }
                head.append(contentsOf: chunk[0..<count])
            }
            let text = String(decoding: head, as: UTF8.self)
            let line = text.components(separatedBy: "\r\n").first ?? ""
            self.lock.lock()
            self.captured = line
            self.lock.unlock()
        }
    }

    /// 等待捕获完成并返回首个请求行；返回前关闭监听。
    func finish() -> String? {
        _ = finished.wait(timeout: .now() + 5)
        Darwin.close(listenFD)
        lock.lock()
        defer { lock.unlock() }
        return captured
    }
}

/// R12G 本地明文中继桩（仅 127.0.0.1）：完成 WS 升级与 challenge/welcome
/// 握手，捕获首个 OPEN 帧载荷并回 ACK，随后排空至对端关闭；用于离线
/// 验证 OPEN 目标编码字节，不拨号、不触真实网络。
final class RelayOpenStub {
    private let listenFD: Int32
    private let lock = NSLock()
    private var openStreamID: UInt32?
    private var openPayload: Data?
    private let finished = DispatchSemaphore(value: 0)
    let port: UInt16

    init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        listenFD = fd
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 1) == 0 else {
            Darwin.close(fd)
            throw CocoaError(.fileReadUnknown)
        }
        var local = sockaddr_in()
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &local) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) }
        }
        port = UInt16(bigEndian: local.sin_port)
        DispatchQueue.global().async { [weak self] in
            guard let self else { return }
            defer { self.finished.signal() }
            let client = accept(self.listenFD, nil, nil)
            guard client >= 0 else { return }
            defer { Darwin.close(client) }
            try? self.converse(client)
        }
    }

    /// 捕获到的 OPEN（流号，载荷）。
    var capturedOpen: (UInt32, Data)? {
        lock.lock()
        defer { lock.unlock() }
        guard let streamID = openStreamID, let payload = openPayload else { return nil }
        return (streamID, payload)
    }

    /// 等待对端关闭后回收监听。
    func finish() {
        _ = finished.wait(timeout: .now() + 5)
        Darwin.close(listenFD)
    }

    private func converse(_ client: Int32) throws {
        let head = try Self.readHead(client)
        let key = Self.header(head, "sec-websocket-key") ?? ""
        let digest = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
        let upgrade = "HTTP/1.1 101 Switching Protocols\r\nupgrade: websocket\r\nconnection: Upgrade\r\n"
            + "sec-websocket-accept: \(digest)\r\n\r\n"
        try Self.send(client, Data(upgrade.utf8))
        let challenge = Data(repeating: 0, count: 32).base64EncodedString()
        try Self.send(client, Self.frame(opcode: 0x1,
            payload: Data("{\"type\":\"challenge\",\"protocol\":\"nps/2\",\"challenge\":\"\(challenge)\"}".utf8)))
        _ = try Self.readFrame(client) // 客户端 HMAC 应答，仅消费不校验。
        let welcome = "{\"type\":\"welcome\",\"protocol\":\"nps/2\",\"firstStreamID\":1,\"npcOnline\":true}"
        try Self.send(client, Self.frame(opcode: 0x1, payload: Data(welcome.utf8)))
        let open = try Self.readFrame(client)
        guard open.opcode == 0x2,
              let relayFrame = RelayFrame.decode(open.payload),
              relayFrame.flags == RelayFrame.flagOpen else { return }
        lock.lock()
        openStreamID = relayFrame.streamID
        openPayload = relayFrame.payload
        lock.unlock()
        guard let ack = RelayFrame.encode(streamID: relayFrame.streamID,
                                          flags: RelayFrame.flagAck, payload: Data()) else { return }
        try Self.send(client, Self.frame(opcode: 0x2, payload: ack))
        while (try? Self.readFrame(client)) != nil {} // 拖出异常（对端关闭 recv 失败）即结止。
    }

    private static func readHead(_ client: Int32) throws -> String {
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while data.range(of: Data("\r\n\r\n".utf8)) == nil {
            let count = recv(client, &chunk, chunk.count, 0)
            guard count > 0 else { throw CocoaError(.fileReadUnknown) }
            data.append(contentsOf: chunk[0..<count])
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func header(_ head: String, _ name: String) -> String? {
        for line in head.components(separatedBy: "\r\n").dropFirst() {
            guard let separator = line.firstIndex(of: ":") else { continue }
            if String(line[..<separator]).lowercased().trimmingCharacters(in: .whitespaces) == name {
                return String(line[line.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func send(_ client: Int32, _ data: Data) throws {
        var sent = 0
        while sent < data.count {
            let count = data.withUnsafeBytes { raw in
                Darwin.send(client, raw.baseAddress!.advanced(by: sent), data.count - sent, 0)
            }
            guard count > 0 else { throw CocoaError(.fileReadUnknown) }
            sent += count
        }
    }

    private static func frame(opcode: UInt8, payload: Data) -> Data {
        var frame = Data([0x80 | opcode])
        if payload.count < 126 {
            frame.append(UInt8(payload.count))
        } else {
            frame.append(UInt8(126))
            frame.append(UInt8(payload.count >> 8 & 0xFF))
            frame.append(UInt8(payload.count & 0xFF))
        }
        frame.append(payload)
        return frame
    }

    private static func readFrame(_ client: Int32) throws -> (opcode: UInt8, payload: Data) {
        let head = try readExact(client, 2)
        let opcode = head[0] & 0x0F
        let maskBit = (head[1] & 0x80) != 0
        var length = Int(head[1] & 0x7F)
        if length == 126 {
            let extended = try readExact(client, 2)
            length = Int(extended[0]) << 8 | Int(extended[1])
        } else if length == 127 {
            throw CocoaError(.fileReadUnknown) // 测试帧远小于 64KiB。
        }
        var mask: [UInt8] = []
        if maskBit { mask = Array(try readExact(client, 4)) }
        var payload = try readExact(client, length)
        if maskBit {
            for index in payload.indices { payload[index] ^= mask[index % 4] }
        }
        return (opcode, payload)
    }

    private static func readExact(_ client: Int32, _ count: Int) throws -> Data {
        var data = Data(count: count)
        var received = 0
        while received < count {
            let size = data.withUnsafeMutableBytes { raw in
                recv(client, raw.baseAddress!.advanced(by: received), count - received, 0)
            }
            guard size > 0 else { throw CocoaError(.fileReadUnknown) }
            received += size
        }
        return data
    }
}
