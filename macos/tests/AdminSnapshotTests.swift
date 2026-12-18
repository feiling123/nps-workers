import Foundation

/// R12B/R13G：AdminSnapshot 管理列表解析测试。独立命令行程序，编译仅需要
/// 本文件与 macos/AdminSnapshot.swift。样本全部自造，不含任何密钥。
@main
struct AdminSnapshotTests {
    static func main() {
        var passed = 0
        var failed = 0

        /// sides 缺省与 online 一致（online = sides.npc）。
        /// 未上报（last_seen_ms 为 0）与已撤销的合法样本一律离线。
        func device(record: String = "11111111111111111111111111111111",
                    id: String = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                    online: Bool = true, lastSeen: Int64 = 18_000,
                    revoked: Bool = false, sides: [String: Any]? = nil,
                    network: Any? = nil) -> [String: Any] {
            var result: [String: Any] =
                ["record_id": record, "device_id": id, "name": "Mac", "created_ms": 1_000,
                 "revision": 1, "revoked": revoked, "online": online, "last_seen_ms": lastSeen,
                 "sides": sides ?? ["npc": online, "mac": false]]
            if let network { result["npc_network"] = network }
            return result
        }
        func list(_ devices: [[String: Any]]) -> Data {
            try! JSONSerialization.data(withJSONObject: ["now_ms": 19_000, "devices": devices])
        }
        func accept(_ label: String, _ data: Data, _ verify: (AdminSnapshot) -> Bool) {
            do {
                if verify(try AdminSnapshot.parse(data)) { passed += 1 }
                else { failed += 1; print("FAIL: \(label)") }
            } catch {
                failed += 1
                print("FAIL: \(label)（应被接受）：\(error)")
            }
        }
        func reject(_ label: String, _ data: Data) {
            do {
                _ = try AdminSnapshot.parse(data)
                failed += 1
                print("FAIL: \(label)（应被拒绝）")
            } catch { passed += 1 }
        }
        func hex32(_ value: UInt64) -> String { String(format: "%032llx", value) }

        // 合法与空列表。
        let board = Data(#"{"now_ms":19000,"devices":[{"record_id":"11111111111111111111111111111111","device_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","name":"Mac","created_ms":1000,"revision":1,"revoked":false,"online":true,"last_seen_ms":18000,"sides":{"npc":true,"mac":false}}]}"#.utf8)
        var invalidRevision = device()
        invalidRevision["revision"] = 0
        reject("旧版本号 0 拒绝", list([invalidRevision]))
        invalidRevision.removeValue(forKey: "revision")
        reject("版本号缺失拒绝", list([invalidRevision]))
        accept("看板样例解析", board) {
            $0.devices.count == 1
                && $0.devices[0].record_id == "11111111111111111111111111111111"
                && $0.devices[0].device_id == "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        }
        accept("空列表接受", list([])) { $0.devices.isEmpty }

        // 轮换保留 record_id；未上报（last_seen_ms 为 0）必须离线。
        accept("轮换保留 record_id", list([device(id: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", online: false, lastSeen: 0)])) {
            $0.devices[0].record_id == "11111111111111111111111111111111"
                && $0.devices[0].device_id == "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        }

        // 重复 ID。
        reject("record_id 重复拒绝", list([device(), device(id: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")]))
        reject("device_id 重复拒绝", list([device(), device(record: "22222222222222222222222222222222")]))

        // 额外字段。
        var extra = device()
        extra["note"] = 1
        reject("设备额外字段拒绝", list([extra]))
        reject("顶层额外字段拒绝",
               try! JSONSerialization.data(withJSONObject: ["now_ms": 19_000, "devices": [], "extra": 1]))
        reject("sides 额外字段拒绝", list([device(online: false, lastSeen: 0,
                                                 sides: ["npc": false, "mac": false, "web": true])]))

        // 在线一致性、撤销与时间。
        reject("online 与 sides.npc 不符拒绝", list([device(sides: ["npc": false, "mac": false])]))
        reject("未上报却在线拒绝", list([device(lastSeen: 0)]))
        reject("撤销仍在线拒绝", list([device(revoked: true)]))
        reject("last_seen 晚于 now 拒绝", list([device(lastSeen: 19_001)]))
        reject("离线负时间拒绝", list([device(online: false, lastSeen: -1)]))

        // 无效 ID。
        reject("device_id 31 位拒绝", list([device(id: "0123456789abcdef0123456789abcde")]))
        reject("record_id 大写拒绝", list([device(record: "0123456789ABCDEF0123456789ABCDEF")]))

        // 数量上限。
        let many = (1...30).map {
            device(record: hex32(UInt64($0)), id: hex32(UInt64($0)), online: false, lastSeen: 0)
        }
        accept("恰好 30 台接受", list(many)) { $0.devices.count == 30 }
        reject("31 台拒绝", list(many + [device(record: hex32(31), id: hex32(31), online: false, lastSeen: 0)]))

        // R13G：npc_network 可选网络信息（离线自造样本）。
        let netFull: [String: Any] = ["ip": "203.0.113.7", "country": "DE", "region": "Bayern",
                                      "city": "München", "organization": "Example Net", "asn": 64_512]
        accept("网络信息全字段接受", list([device(network: netFull)])) {
            let net = $0.devices[0].npc_network
            return net?.ip == "203.0.113.7" && net?.country == "DE" && net?.region == "Bayern"
                && net?.city == "München" && net?.organization == "Example Net" && net?.asn == 64_512
        }
        accept("仅 ip 的最小网络信息接受", list([device(network: ["ip": "2001:db8::1"])])) {
            $0.devices[0].npc_network
                == AdminSnapshot.Network(ip: "2001:db8::1", country: nil, region: nil,
                                         city: nil, organization: nil, asn: nil)
        }
        accept("npc_network 为 null 接受", list([device(network: NSNull())])) {
            $0.devices[0].npc_network == nil
        }
        accept("旧响应无网络字段接受", list([device()])) {
            $0.devices[0].npc_network == nil
        }
        accept("可选字段为 null 接受", list([device(network: ["ip": "192.168.1.10", "country": NSNull(), "asn": NSNull()])])) {
            $0.devices[0].npc_network?.country == nil && $0.devices[0].npc_network?.asn == nil
        }
        accept("asn 上限接受", list([device(network: ["ip": "203.0.113.7", "asn": 4_294_967_295])])) {
            $0.devices[0].npc_network?.asn == 4_294_967_295
        }
        accept("region 恰 128 标量接受", list([device(network: ["ip": "203.0.113.7", "region": String(repeating: "a", count: 128)])])) {
            $0.devices[0].npc_network?.region?.count == 128
        }
        accept("organization 恰 256 标量接受", list([device(network: ["ip": "203.0.113.7", "organization": String(repeating: "c", count: 256)])])) {
            $0.devices[0].npc_network?.organization?.count == 256
        }

        reject("网络信息未定义键拒绝", list([device(network: ["ip": "203.0.113.7", "hostname": "x"])]))
        reject("网络信息缺 ip 拒绝", list([device(network: ["country": "DE"])]))
        reject("非法 IPv4 拒绝", list([device(network: ["ip": "999.1.1.1"])]))
        reject("IP 内嵌空字符拒绝", list([device(network: ["ip": "203.0.113.7\u{0}suffix"])]))
        reject("IPv4 缺段拒绝", list([device(network: ["ip": "1.2.3"])]))
        reject("非法 IPv6 拒绝", list([device(network: ["ip": "1::2::3"])]))
        reject("非地址 ip 拒绝", list([device(network: ["ip": "example.invalid"])]))
        reject("country 三位拒绝", list([device(network: ["ip": "203.0.113.7", "country": "DEU"])]))
        reject("country 小写拒绝", list([device(network: ["ip": "203.0.113.7", "country": "de"])]))
        reject("region 控制字符拒绝", list([device(network: ["ip": "203.0.113.7", "region": "Ba\u{0}"])]))
        reject("region 超长拒绝", list([device(network: ["ip": "203.0.113.7", "region": String(repeating: "a", count: 129)])]))
        reject("city 超长拒绝", list([device(network: ["ip": "203.0.113.7", "city": String(repeating: "b", count: 129)])]))
        reject("organization 超长拒绝", list([device(network: ["ip": "203.0.113.7", "organization": String(repeating: "c", count: 257)])]))
        reject("asn 为 0 拒绝", list([device(network: ["ip": "203.0.113.7", "asn": 0])]))
        reject("asn 超上限拒绝", list([device(network: ["ip": "203.0.113.7", "asn": 4_294_967_296])]))
        reject("asn 负数拒绝", list([device(network: ["ip": "203.0.113.7", "asn": -1])]))

        if failed > 0 { exit(1) }
        print("PASS: AdminSnapshot parse (\(passed) checks)")
    }
}
