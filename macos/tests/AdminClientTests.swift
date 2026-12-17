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
        let args = Array(CommandLine.arguments.dropFirst())
        guard let port = UInt16(args.first ?? ""), port > 0, let token = readLine()
            else { throw AdminClient.Failure.invalid }
        // admin-client-check.mjs 的 --admin-path 透传：第二个参数或 ADMIN_PATH 环境变量
        // 携带自定义管理前缀（尾斜杠归一，空回默认 /admin）。
        var adminPath = "/admin"
        if args.count > 1 { adminPath = args[1] }
        else if let env = ProcessInfo.processInfo.environment["ADMIN_PATH"], !env.isEmpty { adminPath = env }
        while adminPath.count > 1 && adminPath.hasSuffix("/") { adminPath.removeLast() }
        guard let base = URL(string: "http://127.0.0.1:\(port)") else { throw AdminClient.Failure.invalid }
        // R12F：管理 URL 四元组构造、自定义 path 的列表/轮换/审计 URL、
        // 尾斜杠归一、默认派生与旧端点兼容（离线断言，不触网络）。
        let custom = AdminClient(scheme: "https", host: "www.test.com", port: 8443, path: "/adminpath")
        let sample = String(repeating: "1", count: 32)
        guard custom.endpoint.absoluteString == "https://www.test.com:8443/adminpath",
              custom.requestURL(resource: "devices", path: "").absoluteString
                == "https://www.test.com:8443/adminpath/devices",
              custom.requestURL(resource: "devices", path: "/" + sample + "/rotate").absoluteString
                == "https://www.test.com:8443/adminpath/devices/\(sample)/rotate",
              custom.requestURL(resource: "audit", path: "").absoluteString
                == "https://www.test.com:8443/adminpath/audit",
              AdminClient(scheme: "https", host: "www.test.com", port: 8443, path: "/adminpath/")
                .requestURL(resource: "devices", path: "").absoluteString
                == "https://www.test.com:8443/adminpath/devices",
              AdminClient(scheme: "https", host: "www.test.com", port: 8443).endpoint.absoluteString
                == "https://www.test.com:8443/admin",
              AdminClient(endpoint: base).requestURL(resource: "devices", path: "").absoluteString
                == "http://127.0.0.1:\(port)/admin/devices"
        else { throw AdminClient.Failure.invalid }
        let client = AdminClient(scheme: "http", host: "127.0.0.1", port: port, path: adminPath)
        do {
            _ = try await client.list(String(repeating: "x", count: 64))
            throw AdminClient.Failure.invalid
        } catch AdminClient.Failure.unauthorized {}
        do {
            _ = try await AdminClient(scheme: "http", host: "127.0.0.1", port: port,
                                       path: "/redirect" + adminPath).list(token)
            throw AdminClient.Failure.invalid
        } catch AdminClient.Failure.unavailable {}
        let first = try await client.issue(token, name: "测试 Mac")
        let initial = try await client.list(token)
        guard initial.devices.count == 1, let device = initial.devices.first,
              device.device_id == first.device_id, !device.online, device.name == "测试 Mac"
        else { throw AdminClient.Failure.invalid }
        let peer = AdminClient(scheme: "http", host: "127.0.0.1", port: port, path: adminPath)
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
