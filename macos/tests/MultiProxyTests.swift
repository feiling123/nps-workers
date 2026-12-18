import Foundation

@main
struct MultiProxyTests {
    @MainActor
    static func wait(_ label: String, until condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        print("FAIL: \(label)")
        exit(1)
    }

    static func receive(_ connection: TCPConnection, _ value: Data) {
        var bytes = Data()
        while bytes.count < value.count, let chunk = connection.read(max: value.count - bytes.count) {
            bytes.append(chunk)
        }
        precondition(bytes == value, "Incorrect proxy response")
    }

    static func connect(_ port: UInt16, backend: UInt16, socks: Bool = false) throws -> TCPConnection {
        let connection = try TCPConnection(port: port)
        if socks {
            connection.write(Data([5, 1, 0]))
            receive(connection, Data([5, 0]))
            connection.write(Data([5, 1, 0, 1, 127, 0, 0, 1, UInt8(backend >> 8), UInt8(backend & 0xff)]))
            receive(connection, ProxyHandshake.socks5SuccessReply())
        } else {
            connection.write(Data("CONNECT 127.0.0.1:\(backend) HTTP/1.1\r\n\r\n".utf8))
            receive(connection, ProxyHandshake.httpSuccessReply())
        }
        return connection
    }

    static func ping(_ connections: [(TCPConnection, String)]) {
        for (socket, _) in connections { precondition(socket.write(Data("ping\n".utf8))) }
        for (socket, letter) in connections.reversed() { receive(socket, Data((letter + "\n").utf8)) }
    }

    // One client per process. Wait until both have authenticated before OPEN.
    // Args: <relayPort> --client <tag> <backendPort>；目标为真实回环后端。
    @MainActor static func runMac(_ tag: String, key: String, backend: UInt16) async throws {
        let controller = ProxyController()
        controller.mode = .cloudflare
        controller.keyHex = key
        controller.start()
        try await wait("mac ready") { controller.running }
        print("READY")
        fflush(stdout)
        precondition(readLine() == "OPEN")
        let connection = try connect(controller.listenPort, backend: backend, socks: tag == "second")
        defer { controller.stop() }
        while let command = readLine() {
            switch command {
            case "PING":
                let bytes = Data(("request-" + tag).utf8)
                precondition(connection.write(bytes))
                receive(connection, bytes)
                print("MATCH")
                fflush(stdout)
            case "STOP":
                controller.stop()
                precondition(connection.read() == nil)
                return
            case "ROTATE":
                try await wait("rotation disconnected mac") { !controller.busy }
                precondition(connection.read() == nil && controller.listenPort == 0)
                return
            default: fatalError("unexpected command")
            }
        }
        fatalError("lost test driver")
    }

    @MainActor static func main() async throws {
        let arguments = CommandLine.arguments
        if arguments.count == 5 && arguments[2] == "--client" {
            guard let backend = UInt16(arguments[4]) else { fatalError("backend port") }
            try await runMac(arguments[3], key: readLine()!, backend: backend)
            return
        }
        guard arguments.count >= 5, let _ = UInt16(arguments[1]),
              let backendA = UInt16(arguments[2]), let backendB = UInt16(arguments[3]),
              let backendC = UInt16(arguments[4]) else { fatalError("usage: <relayPort> <backendA> <backendB> <backendC> [--example-ports]") }
        let keys = try JSONDecoder().decode([String].self, from: Data(readLine()!.utf8))
        let list = ProxyList()
        defer { list.close() }
        // R12I：列表默认为空，自行添加三台（端口 1080/1081/1082）。
        for _ in 0..<3 { list.add() }
        let items = list.items
        precondition(items.count == 3 && keys.count == 3)
        if !CommandLine.arguments.contains("--example-ports") {
            let reserved = try items.map { _ in try LoopbackProxy(backend: { _ in nil }) }
            for (item, listener) in zip(items, reserved) { item.portText = String(listener.port) }
            reserved.forEach { $0.stop() }
        }
        for (item, key) in zip(items, keys) {
            item.keyHex = key
            list.start(item)
        }
        list.add()
        let duplicate = list.items.last!
        duplicate.keyHex = keys[0]
        precondition(list.problem(for: duplicate)?.contains("设备") == true)
        list.start(duplicate)
        precondition(!duplicate.busy)
        list.remove(duplicate)
        try await wait("three active proxies") { list.runningCount == 3 }
        for item in items {
            precondition(item.listenPort == item.requestedPort)
            print("PASS: \(item.name) 127.0.0.1:\(item.listenPort)")
        }
        // R12J：同步点——等外部驱动探活三个监听后才继续内部流程。
        print("EXTERNAL_PROBE_READY")
        fflush(stdout)
        precondition(readLine() == "EXTERNAL_DONE")
        let a = try connect(items[0].listenPort, backend: backendA)
        let b = try connect(items[1].listenPort, backend: backendB, socks: true)
        let c = try connect(items[2].listenPort, backend: backendC)
        ping([(a,"A"), (b,"B"), (c,"C")])
        items[0].stop()
        precondition(a.read() == nil && list.runningCount == 2)
        print("A_STOPPED")
        fflush(stdout)
        ping([(b,"B"), (c,"C")])
        print("REVOKE_B")
        fflush(stdout)
        try await wait("B revoked") { !items[1].busy }
        precondition(b.read() == nil && list.runningCount == 1)
        ping([(c,"C")])
        list.start(items[0])
        try await wait("A restarted") { items[0].running }
        let again = try connect(items[0].listenPort, backend: backendA, socks: true)
        ping([(again,"A"), (c,"C")])
        // R12J：同步点——同端口重启后等外部驱动验证再收尾。
        print("A_RESTARTED")
        fflush(stdout)
        precondition(readLine() == "EXTERNAL_DONE")
        list.close()
        precondition(again.read() == nil && c.read() == nil)
        precondition(items.allSatisfy { !$0.busy && $0.keyHex.isEmpty })
        print("PASS: isolated traffic, stop A, revoke B, restart A, close all")
    }
}
