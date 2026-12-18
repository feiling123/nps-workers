import Foundation

@main
struct AdminClientTests {
    static func main() async {
        do {
            try await exercise()
            print("PASS: Swift owner API, concurrent edits and rotation/deletion, stale edits, lost rotation recovery, audit, removal and redirect rejection")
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

        // 沿用两个独立会话及构建指定的管理路径。丢包注入已由前面的轮换消耗。
        let issuedOne = try await client.issue(token, name: "并发 Mac 一")
        let issuedTwo = try await peer.issue(token, name: "并发 Mac 二")
        let pair = try await client.list(token)
        guard pair.devices.count == 2,
              let one = pair.devices.first(where: { $0.device_id == issuedOne.device_id }),
              let two = pair.devices.first(where: { $0.device_id == issuedTwo.device_id }),
              one.revision == 1, two.revision == 1,
              one.name == "并发 Mac 一", two.name == "并发 Mac 二"
        else { throw AdminClient.Failure.invalid }

        // 同一版本同时改名：恰一成功、恰一 stale。
        async let renameA = attempt { try await client.update(token, device: one, name: "并发改名一") }
        async let renameB = attempt { try await peer.update(token, device: one, name: "并发改名二") }
        let renameOutcomes = [await renameA, await renameB]
        guard renameOutcomes.filter({ $0 == nil }).count == 1,
              renameOutcomes.filter({ failure($0) == .stale }).count == 1
        else { throw AdminClient.Failure.invalid }
        let renamedList = try await client.list(token)
        guard let oneNow = renamedList.devices.first(where: { $0.record_id == one.record_id }),
              let twoNow = renamedList.devices.first(where: { $0.device_id == two.device_id }),
              oneNow.revision == 2, twoNow.revision == 1
        else { throw AdminClient.Failure.invalid }

        // 不同设备同时修改：各自成功。
        async let touchA = attempt { try await client.update(token, device: oneNow, name: "并发各自一") }
        async let touchB = attempt { try await peer.update(token, device: twoNow, name: "并发各自二") }
        guard await touchA == nil, await touchB == nil else { throw AdminClient.Failure.invalid }
        let touchedList = try await peer.list(token)
        guard let twoFresh = touchedList.devices.first(where: { $0.device_id == twoNow.device_id }),
              twoFresh.revision == 2, twoFresh.name == "并发各自二",
              touchedList.devices.first(where: { $0.record_id == one.record_id })?.revision == 3
        else { throw AdminClient.Failure.invalid }

        // 同时轮换与删除同一设备：只能一个成功，另一方为 missing 或 stale。
        async let rotateTwo = attempt { _ = try await client.issue(token, replacing: twoFresh) }
        async let removeTwo = attempt { try await peer.remove(token, device: twoFresh) }
        let clashOutcomes = [await rotateTwo, await removeTwo]
        guard clashOutcomes.filter({ $0 == nil }).count == 1,
              clashOutcomes.compactMap(failure).allSatisfy({ $0 == .missing || $0 == .stale })
        else { throw AdminClient.Failure.invalid }

        // 核对最终状态与版本。
        let settled = try await peer.list(token)
        guard let survivor = settled.devices.first(where: { $0.record_id == one.record_id }),
              survivor.device_id == issuedOne.device_id,
              survivor.name == "并发各自一", survivor.revision == 3
        else { throw AdminClient.Failure.invalid }
        if clashOutcomes[0] == nil {
            // 轮换胜出：同记录换新 device_id，版本 3，名称保留。
            guard settled.devices.count == 2,
                  let rotated = settled.devices.first(where: { $0.record_id == two.record_id }),
                  rotated.device_id != two.device_id, rotated.revision == 3,
                  rotated.name == "并发各自二"
            else { throw AdminClient.Failure.invalid }
        } else {
            // 删除胜出：记录二不复存在。
            guard settled.devices.count == 1,
                  !settled.devices.contains(where: { $0.record_id == two.record_id })
            else { throw AdminClient.Failure.invalid }
        }

        // 清空测试设备。
        for remain in settled.devices { try await client.remove(token, device: remain) }
        let empty = try await client.list(token)
        guard empty.devices.isEmpty else { throw AdminClient.Failure.invalid }
    }

    /// R13C：把可抛错的异步操作包成返回 Error? 的并发子任务（nil = 成功）。
    private static func attempt(_ work: @escaping () async throws -> Void) async -> Error? {
        do { try await work() } catch { return error }
        return nil
    }

    /// R13C：提取 AdminClient.Failure 类别，便于断言 stale / missing。
    private static func failure(_ error: Error?) -> AdminClient.Failure? {
        error as? AdminClient.Failure
    }
}
