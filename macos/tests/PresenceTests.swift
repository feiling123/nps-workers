import Foundation

/// R09：Presence 清单解析测试。独立命令行程序，编译仅需要本文件与
/// macos/Presence.swift。数据全部为测试内自造临时样本。
@main
struct PresenceTests {
    static func main() {
        let now: Int64 = 1_800_000_000_000
        var passed = 0
        var failed = 0

        func check(_ label: String, _ condition: @autoclosure () -> Bool) {
            if condition() { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
        }

        func sameError(_ thrown: Error, _ expected: PresenceError) -> Bool {
            (thrown as? PresenceError) == expected
        }

        /// 六字段设备构造。
        func device(id: String = "0123456789abcdef0123456789abcdef", platform: String = "darwin",
                    architecture: String = "arm64", lastSeen: Int64, samples: Any = 3,
                    online: Bool? = nil) -> [String: Any] {
            let computed = now - lastSeen < Presence.onlineWindowMS
            return ["device_id": id, "platform": platform, "architecture": architecture,
                    "last_seen_ms": lastSeen, "samples": samples,
                    "online": online ?? computed]
        }

        func list(_ devices: [[String: Any]], now: Any = now) -> Data {
            try! JSONSerialization.data(withJSONObject: ["now_ms": now, "devices": devices])
        }

        func accept(_ label: String, _ data: Data, _ verify: (Presence) -> Bool) {
            do {
                let parsed = try Presence.parse(data)
                if verify(parsed) { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
            } catch {
                failed += 1
                print("FAIL: \(label)（应被接受）：\(error)")
            }
        }

        func reject(_ label: String, _ data: Data, _ expected: PresenceError) {
            do {
                _ = try Presence.parse(data)
                failed += 1
                print("FAIL: \(label)（应被拒绝）")
            } catch {
                if sameError(error, expected) { passed += 1 }
                else { failed += 1; print("FAIL: \(label) 错误不符：\(error)") }
            }
        }

        // 正常与边界。
        accept("单台在线解析", list([device(lastSeen: now - 4_999)])) { parsed in
            parsed.nowMS == now && parsed.devices.count == 1
                && parsed.devices[0].id == "0123456789abcdef0123456789abcdef"
                && parsed.devices[0].platform == "darwin" && parsed.devices[0].architecture == "arm64"
                && parsed.devices[0].lastSeenMS == now - 4_999 && parsed.devices[0].samples == 3
                && parsed.devices[0].online
        }
        accept("差距 0 与 14999 均在线", list([device(lastSeen: now), device(id: "ffffffffffffffffffffffffffffffff", lastSeen: now - 14_999)])) { parsed in
            parsed.devices.count == 2 && parsed.devices.allSatisfy(\.online)
        }
        accept("差距 15000 与更大均离线", list([device(lastSeen: now - 15_000), device(id: "ffffffffffffffffffffffffffffffff", lastSeen: now - 60_000)])) { parsed in
            parsed.devices.count == 2 && !parsed.devices.contains(where: \.online)
        }
        accept("空清单接受", list([])) { parsed in parsed.devices.isEmpty && parsed.nowMS == now }
        let many = (1...30).map { i in
            device(id: String(format: "%032llx", UInt64(i)), lastSeen: now - 1_000)
        }
        accept("恰好 30 台接受", list(many)) { parsed in parsed.devices.count == 30 }

        // 顶层契约。
        reject("非 JSON 拒绝", Data("not json".utf8), .notJSON)
        reject("顶层数组拒绝", Data("[1,2]".utf8), .notObject)
        reject("缺 now_ms 拒绝", try! JSONSerialization.data(withJSONObject: ["devices": []]),
               .missingFields(["now_ms"]))
        reject("顶层未知字段拒绝", try! JSONSerialization.data(withJSONObject: ["now_ms": now, "devices": [], "extra": 1]),
               .unknownFields(["extra"]))
        reject("now_ms 为字符串拒绝", list([], now: "x"), .fieldType(field: "now_ms", expected: "整数（UTC 毫秒）"))
        reject("now_ms 为布尔拒绝", list([], now: true), .fieldType(field: "now_ms", expected: "整数（UTC 毫秒）"))
        reject("now_ms 为小数拒绝", list([], now: 1.5), .fieldType(field: "now_ms", expected: "整数（UTC 毫秒）"))
        reject("now_ms 非正拒绝", list([], now: 0), .nowNotPositive)
        reject("devices 非数组拒绝", try! JSONSerialization.data(withJSONObject: ["now_ms": now, "devices": "x"]),
               .fieldType(field: "devices", expected: "对象数组"))
        reject("设备元素非对象拒绝", Data(#"{"now_ms":\#(now),"devices":["x"]}"#.utf8),
               .fieldType(field: "devices", expected: "对象数组"))
        reject("31 台拒绝", list(many + [device(id: String(format: "%032llx", UInt64(31)), lastSeen: now)]),
               .tooManyDevices(31))

        // 设备字段契约。
        let base = device(lastSeen: now - 1_000)
        var missing = base
        missing.removeValue(forKey: "platform")
        reject("设备缺字段拒绝", list([missing]), .missingFields(["platform"]))
        var extra = base
        extra["note"] = 1
        reject("设备未知字段拒绝", list([extra]), .unknownFields(["note"]))
        reject("ID 31 位拒绝", list([device(id: "0123456789abcdef0123456789abcde", lastSeen: now)]),
               .deviceIDLength(31))
        reject("ID 大写拒绝", list([device(id: "0123456789ABCDEF0123456789ABCDEF", lastSeen: now)]),
               .deviceIDCharacters)
        reject("platform 非法拒绝", list([device(platform: "Darwin", lastSeen: now)]), .platformValue("Darwin"))
        reject("architecture 非法拒绝", list([device(architecture: "amd", lastSeen: now)]), .architectureValue("amd"))
        var stringSeen = device(lastSeen: now)
        stringSeen["last_seen_ms"] = "x"
        reject("last_seen 为字符串拒绝", list([stringSeen]),
               .fieldType(field: "last_seen_ms", expected: "整数（UTC 毫秒）"))
        reject("last_seen 非正拒绝", list([device(lastSeen: 0)]), .lastSeenNotPositive)
        reject("last_seen 晚于 now 拒绝", list([device(lastSeen: now + 1)]), .lastSeenAfterNow)
        reject("samples 为 0 拒绝", list([device(lastSeen: now, samples: 0)]), .samplesNotPositive)
        reject("samples 超出 JSON 安全整数范围", list([device(lastSeen: now, samples: 9_007_199_254_740_992)]),
               .fieldType(field: "samples", expected: "正整数"))
        reject("now_ms 超出 JSON 安全整数范围", list([], now: 9_007_199_254_740_992),
               .fieldType(field: "now_ms", expected: "整数（UTC 毫秒）"))
        reject("samples 为小数拒绝", list([device(lastSeen: now, samples: 2.5)]),
               .fieldType(field: "samples", expected: "正整数"))
        var numericOnline = device(lastSeen: now)
        numericOnline["online"] = 1
        reject("online 为数字拒绝", list([numericOnline]),
               .fieldType(field: "online", expected: "布尔"))
        reject("在线窗口内 online=false 拒绝", list([device(lastSeen: now - 1_000, online: false)]),
               .onlineMismatch)
        reject("差距 15000 online=true 拒绝", list([device(lastSeen: now - 15_000, online: true)]),
               .onlineMismatch)
        reject("重复 ID 拒绝", list([device(lastSeen: now), device(lastSeen: now - 2_000)]),
               .duplicateID("0123456789abcdef0123456789abcdef"))

        if failed > 0 { exit(1) }
        print("PASS: presence list parse, bounds and rejects (\(passed) checks)")
    }
}
