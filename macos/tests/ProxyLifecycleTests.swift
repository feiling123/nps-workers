// Local-only controller tests. The runner supplies an ephemeral managed device.
import Foundation

@main
struct ProxyLifecycleTests {
    @MainActor
    static func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        fatalError("Timed out waiting for controller state")
    }

    @MainActor
    static func main() async throws {
        let controller = ProxyController()
        controller.mode = .cloudflare
        controller.keyHex = readLine()!
        let scenario = CommandLine.arguments[2]
        controller.start()
        switch scenario {
        case "offline":
            try await waitUntil { controller.logLines.contains { $0.contains("设备离线") } }
            precondition(!controller.running && controller.listenPort == 0)
        case "cancel":
            controller.stop()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            precondition(!controller.running && controller.listenPort == 0)
        case "refused":
            try await waitUntil { controller.running }
            let http = try TCPConnection(port: controller.listenPort)
            http.write(Data("CONNECT example.invalid:443 HTTP/1.1\r\n\r\n".utf8))
            precondition(http.read() == ProxyHandshake.httpFailureReply())
            let socks = try TCPConnection(port: controller.listenPort)
            socks.write(Data([5, 1, 0]))
            precondition(socks.read() == Data([5, 0]))
            socks.write(Data([5, 1, 0, 1, 127, 0, 0, 1, 0, 80]))
            precondition(socks.read() == ProxyHandshake.socks5FailureReply())
            controller.stop()
        case "revoke":
            try await waitUntil { controller.running }
            let port = controller.listenPort
            let existing = try TCPConnection(port: port)
            existing.write(Data([5, 1, 0]))
            precondition(existing.read() == Data([5, 0]))
            print("REVOKE")
            fflush(stdout)
            try await waitUntil { !controller.running }
            precondition(existing.read() == nil)
            precondition((try? TCPConnection(port: port)) == nil)
        default: fatalError("Unexpected test scenario")
        }
        print("PASS: proxy lifecycle " + scenario)
    }
}
