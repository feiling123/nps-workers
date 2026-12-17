import Foundation

@main
struct SnapshotTests {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let validID = "0123456789abcdef0123456789abcdef"
        let valid = #"{"device_id":"\#(validID)","platform":"darwin","architecture":"arm64","reported_ms":1700000000000,"observed_ms":1700000000001}"#
        var passed = 0
        var failed = 0

        func check(_ label: String, _ condition: @autoclosure () -> Bool) {
            if condition() { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
        }

        func reject(_ label: String, _ input: String, _ expected: SnapshotError) {
            do {
                _ = try StatusSnapshot.parse(Data(input.utf8), now: now)
                failed += 1
                print("FAIL: \(label)（应被拒绝）")
            } catch let error as SnapshotError where error == expected {
                passed += 1
            } catch let error as SnapshotError {
                failed += 1
                print("FAIL: \(label) 期望「\(expected.errorDescription ?? "")」实际「\(error.errorDescription ?? "")」")
            } catch {
                failed += 1
                print("FAIL: \(label) 抛出非 SnapshotError：\(error)")
            }
        }

        // 有效报告与边界：observed == reported、observed == 当前时间均有效。
        let snapshot = try StatusSnapshot.parse(Data(valid.utf8), now: now)
        check("有效报告字段", snapshot.deviceID == validID && snapshot.platform == "darwin"
              && snapshot.architecture == "arm64")
        check("有效报告时间换算", snapshot.reportedAt.timeIntervalSince1970 == 1_700_000_000
              && snapshot.observedAt.timeIntervalSince1970 == 1_700_000_000.001)
        check("上报时间等于接收时间有效",
              (try? StatusSnapshot.parse(Data(valid.replacingOccurrences(of: "1700000000001", with: "1700000000000").utf8), now: now)) != nil)
        check("接收时间等于当前时间有效",
              (try? StatusSnapshot.parse(Data(valid.replacingOccurrences(of: "1700000000001", with: "1800000000000").utf8), now: now)) != nil)

        // 无效快照：超限、非 JSON、非对象、字段集合不符。
        reject("超过 64 KiB", String(repeating: " ", count: 65537) + valid,
               .tooLarge(bytes: 65537 + valid.count))
        reject("空数据", "", .notJSON)
        reject("截断 JSON", "{\"device_id\":", .notJSON)
        reject("顶层字符串", "\"hello\"", .notJSON)
        reject("顶层数组", "[1,2]", .notObject)
        reject("缺少字段", valid.replacingOccurrences(of: "\"platform\":\"darwin\",", with: ""),
               .missingFields(["platform"]))
        reject("缺少多个字段", valid.replacingOccurrences(of: "\"platform\":\"darwin\",", with: "")
               .replacingOccurrences(of: "\"architecture\":\"arm64\",", with: ""),
               .missingFields(["platform", "architecture"]))
        reject("未知字段", valid.replacingOccurrences(of: "{", with: "{\"online\":true,"),
               .unknownFields(["online"]))

        // 字段类型不符：字符串字段与毫秒字段分别给出具体字段名。
        reject("platform 为数字", valid.replacingOccurrences(of: "\"darwin\"", with: "3"),
               .fieldType(field: "platform", expected: "字符串"))
        reject("device_id 为 null", valid.replacingOccurrences(of: "\"\(validID)\"", with: "null"),
               .fieldType(field: "device_id", expected: "字符串"))
        reject("reported_ms 为字符串", valid.replacingOccurrences(of: "1700000000000", with: "\"1700000000000\""),
               .fieldType(field: "reported_ms", expected: "整数（UTC 毫秒）"))
        reject("observed_ms 为 null", valid.replacingOccurrences(of: "1700000000001", with: "null"),
               .fieldType(field: "observed_ms", expected: "整数（UTC 毫秒）"))
        reject("reported_ms 为布尔", valid.replacingOccurrences(of: "1700000000000", with: "true"),
               .fieldType(field: "reported_ms", expected: "整数（UTC 毫秒）"))
        reject("reported_ms 为小数", valid.replacingOccurrences(of: "1700000000000", with: "1700000000000.5"),
               .fieldType(field: "reported_ms", expected: "整数（UTC 毫秒）"))
        reject("reported_ms 溢出", valid.replacingOccurrences(of: "1700000000000", with: "99999999999999999999"),
               .fieldType(field: "reported_ms", expected: "整数（UTC 毫秒）"))

        // 格式错误：设备标识、平台与架构取值。
        reject("device_id 31 位", valid.replacingOccurrences(of: validID, with: "0123456789abcdef0123456789abcde"),
               .deviceIDLength(31))
        reject("device_id 33 位", valid.replacingOccurrences(of: validID, with: "0123456789abcdef0123456789abcdef0"),
               .deviceIDLength(33))
        reject("device_id 大写", valid.replacingOccurrences(of: validID, with: "0123456789ABCDEF0123456789ABCDEF"),
               .deviceIDCharacters)
        reject("device_id 非十六进制", valid.replacingOccurrences(of: validID, with: "0123456789abcdef0123456789abcdeg"),
               .deviceIDCharacters)
        reject("platform 非法", valid.replacingOccurrences(of: "darwin", with: "unknown"),
               .platformValue("unknown"))
        reject("platform 大小写", valid.replacingOccurrences(of: "darwin", with: "Darwin"),
               .platformValue("Darwin"))
        reject("architecture 非法", valid.replacingOccurrences(of: "arm64", with: "amd"),
               .architectureValue("amd"))

        // 时间顺序：非正数、晚于接收时间、晚于当前时间。
        reject("reported_ms 为 0", valid.replacingOccurrences(of: "1700000000000", with: "0"),
               .reportedNotPositive)
        reject("reported_ms 为负", valid.replacingOccurrences(of: "1700000000000", with: "-5"),
               .reportedNotPositive)
        reject("上报晚于接收", valid.replacingOccurrences(of: "1700000000000", with: "1700000000002"),
               .observedBeforeReported)
        reject("接收时间在未来", valid.replacingOccurrences(of: "1700000000001", with: "1800000000001"),
               .observedInFuture)

        // R02：两份同设备快照的纯函数对比。
        func make(id: String = validID, platform: String = "darwin", architecture: String = "arm64",
                  reported: Double, observed: Double) -> StatusSnapshot {
            StatusSnapshot(deviceID: id, platform: platform, architecture: architecture,
                           reportedAt: Date(timeIntervalSince1970: reported),
                           observedAt: Date(timeIntervalSince1970: observed))
        }
        let firstReport = make(reported: 1_700_000_000, observed: 1_700_000_001)
        let twin = make(reported: 1_700_000_000, observed: 1_700_000_001)
        let otherDevice = make(id: "fedcba9876543210fedcba9876543210",
                               reported: 1_700_000_500, observed: 1_700_000_500)
        check("内容一致判相同", StatusSnapshot.compare(first: firstReport, second: twin)
              == SnapshotComparison(verdict: .identical, platformChanged: false, architectureChanged: false))
        check("不同设备不可比较", StatusSnapshot.compare(first: firstReport, second: otherDevice).verdict == .differentDevice)
        check("不同设备不标记变化", StatusSnapshot.compare(first: firstReport, second: otherDevice)
              == SnapshotComparison(verdict: .differentDevice, platformChanged: false, architectureChanged: false))
        check("第二份较新", StatusSnapshot.compare(first: firstReport, second: make(reported: 1_700_000_001, observed: 1_700_000_001)).verdict == .secondNewer)
        check("第二份较旧", StatusSnapshot.compare(first: make(reported: 1_700_000_001, observed: 1_700_000_001), second: firstReport).verdict == .secondOlder)
        check("毫秒级先后仍可分辨", StatusSnapshot.compare(first: firstReport, second: make(reported: 1_700_000_000.001, observed: 1_700_000_000.001)).verdict == .secondNewer)
        check("较新且平台架构均变化", StatusSnapshot.compare(first: firstReport, second: make(platform: "linux", architecture: "amd64", reported: 1_700_000_002, observed: 1_700_000_003))
              == SnapshotComparison(verdict: .secondNewer, platformChanged: true, architectureChanged: true))
        check("较旧且架构变化", StatusSnapshot.compare(first: make(architecture: "amd64", reported: 1_700_000_005, observed: 1_700_000_005), second: firstReport)
              == SnapshotComparison(verdict: .secondOlder, platformChanged: false, architectureChanged: true))
        check("同时间平台不同判冲突", StatusSnapshot.compare(first: firstReport, second: make(platform: "linux", reported: 1_700_000_000, observed: 1_700_000_001))
              == SnapshotComparison(verdict: .conflicting, platformChanged: true, architectureChanged: false))
        check("同时间架构不同判冲突", StatusSnapshot.compare(first: firstReport, second: make(architecture: "amd64", reported: 1_700_000_000, observed: 1_700_000_001))
              == SnapshotComparison(verdict: .conflicting, platformChanged: false, architectureChanged: true))
        check("同时间仅接收时间不同判冲突", StatusSnapshot.compare(first: firstReport, second: make(reported: 1_700_000_000, observed: 1_700_000_002))
              == SnapshotComparison(verdict: .conflicting, platformChanged: false, architectureChanged: false))
        let newerJSON = #"{"device_id":"\#(validID)","platform":"windows","architecture":"amd64","reported_ms":1700000009000,"observed_ms":1700000009000}"#
        let parsedNewer = try StatusSnapshot.parse(Data(newerJSON.utf8), now: now)
        check("解析后对比判定较新", StatusSnapshot.compare(first: snapshot, second: parsedNewer)
              == SnapshotComparison(verdict: .secondNewer, platformChanged: true, architectureChanged: true))

        // 中文提示必须完整、可定位字段并给出期望值。
        let representatives: [SnapshotError] = [
            .tooLarge(bytes: 70000), .notJSON, .notObject,
            .missingFields(["device_id"]), .unknownFields(["online"]),
            .fieldType(field: "platform", expected: "字符串"),
            .deviceIDLength(31), .deviceIDCharacters,
            .platformValue("unknown"), .architectureValue("amd"),
            .reportedNotPositive, .observedBeforeReported, .observedInFuture,
        ]
        check("所有错误均有中文提示",
              representatives.allSatisfy { $0.errorDescription?.hasSuffix("。") == true })
        check("上限提示含 65536", SnapshotError.tooLarge(bytes: 70000).errorDescription?.contains("65536") == true)
        check("类型提示指明字段", SnapshotError.fieldType(field: "observed_ms", expected: "整数（UTC 毫秒）")
              .errorDescription?.contains("observed_ms") == true)
        check("顺序提示同时指明两字段", SnapshotError.observedBeforeReported.errorDescription?
              .contains("observed_ms") == true
              && SnapshotError.observedBeforeReported.errorDescription?.contains("reported_ms") == true)

        if CommandLine.arguments.count == 2 {
            let file = URL(fileURLWithPath: CommandLine.arguments[1])
            let imported = try StatusSnapshot.parse(Data(contentsOf: file), now: Date())
            print("PASS: imported local D1 report (\(imported.platform) \(imported.architecture))")
        }
        if failed > 0 { exit(1) }
        print("PASS: snapshot schema, chronology and Chinese messages (\(passed) checks)")
    }
}
