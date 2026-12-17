import Foundation

@main
struct AdminClientTests {
    static func main() async {
        do {
            try await exercise()
            print("PASS: Swift owner API, stale edits, lost rotation recovery, audit, removal and redirect rejection")
        } catch {
            print("FAIL: Swift owner API test")
            exit(1)
        }
    }

    static func exercise() async throws {
        guard let port = UInt16(CommandLine.arguments.last ?? ""), port > 0,
              let base = URL(string: "http://127.0.0.1:\(port)"), let token = readLine()
            else { throw AdminClient.Failure.invalid }
        let client = AdminClient(endpoint: base)
        do {
            _ = try await client.list(String(repeating: "x", count: 64))
            throw AdminClient.Failure.invalid
        } catch AdminClient.Failure.unauthorized {}
        do {
            _ = try await AdminClient(endpoint: base.appendingPathComponent("redirect")).list(token)
            throw AdminClient.Failure.invalid
        } catch AdminClient.Failure.unavailable {}
        let first = try await client.issue(token, name: "测试 Mac")
        let initial = try await client.list(token)
        guard initial.devices.count == 1, let device = initial.devices.first,
              device.device_id == first.device_id, !device.online, device.name == "测试 Mac"
        else { throw AdminClient.Failure.invalid }
        let peer = AdminClient(endpoint: base)
        let other = try await peer.list(token)
        guard let stale = other.devices.first else { throw AdminClient.Failure.invalid }
        try await client.update(token, device: device, name: "桌面 2")
        do {
            try await peer.update(token, device: stale, name: "不应覆盖")
            throw AdminClient.Failure.invalid
        } catch AdminClient.Failure.stale {}
        let latest = try await peer.list(token)
        guard let renamed = latest.devices.first, renamed.name == "桌面 2", renamed.revision == 2
        else { throw AdminClient.Failure.invalid }
        do {
            _ = try await client.issue(token, replacing: renamed)
            throw AdminClient.Failure.invalid
        } catch AdminClient.Failure.unavailable {}
        let recovered = try await client.list(token)
        guard let current = recovered.devices.first, current.device_id != device.device_id,
              current.revision == 3, current.record_id == device.record_id else { throw AdminClient.Failure.invalid }
        let second = try await client.issue(token, replacing: current)
        let after = try await client.list(token)
        guard let updated = after.devices.first, updated.name == "桌面 2", updated.record_id == first.record_id,
              updated.device_id == second.device_id, second.key != first.key else { throw AdminClient.Failure.invalid }
        try await client.remove(token, device: updated)
        let final = try await client.list(token)
        guard final.devices.isEmpty else { throw AdminClient.Failure.invalid }
        let events = try await peer.history(token).events
        guard events.map(\.action) == ["delete","rotate","rotate","rename","rename","create"],
              events[3].result == "stale", events.allSatisfy({$0.record_id == device.record_id})
        else { throw AdminClient.Failure.invalid }
    }
}
