import Foundation

/// R06：LocalCapture 一次性本地采集的异常回归测试。独立命令行程序，
/// 编译仅需要本文件、macos/LocalCapture.swift 与 macos/StatusSnapshot.swift。
/// 覆盖首次接受、连续四条、重复、倒序、接收回退、ID/平台/架构改变、
/// 非法字段、拒绝后不污染状态、后续正常更新。不新增功能、不联网、
/// 不运行 AppKit、不读写共享文件。
@main
struct CaptureTests {
    static func main() {
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let id = "0123456789abcdef0123456789abcdef"
        var passed = 0
        var failed = 0

        func check(_ label: String, _ condition: @autoclosure () -> Bool) {
            if condition() { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
        }

        /// 五字段快照构造（均为合成样本，不代表设备在线）。
        func report(device: String = id, platform: String = "darwin", architecture: String = "arm64",
                    reported: Int64, observed: Int64) -> Data {
            Data(#"{"device_id":"\#(device)","platform":"\#(platform)","architecture":"\#(architecture)","reported_ms":\#(reported),"observed_ms":\#(observed)}"#.utf8)
        }

        func sameError(_ thrown: Error, _ expected: Error) -> Bool {
            if let thrown = thrown as? LocalCaptureError, let expected = expected as? LocalCaptureError {
                return thrown == expected
            }
            if let thrown = thrown as? SnapshotError, let expected = expected as? SnapshotError {
                return thrown == expected
            }
            return false
        }

        var capture = LocalCapture()

        // 首次接受。
        check("默认 init 为空", capture.latest == nil && capture.count == 0)
        do {
            try capture.accept(report(reported: 1_700_000_000_000, observed: 1_700_000_000_200), now: now)
            check("首次接受", capture.count == 1 && capture.latest?.deviceID == id
                  && capture.latest?.platform == "darwin" && capture.latest?.architecture == "arm64")
        } catch { check("首次接受", false) }

        // 连续四条：每条 reported 与 observed 均前进。
        do {
            try capture.accept(report(reported: 1_700_000_100_000, observed: 1_700_000_100_200), now: now)
            try capture.accept(report(reported: 1_700_000_200_000, observed: 1_700_000_200_200), now: now)
            try capture.accept(report(reported: 1_700_000_300_000, observed: 1_700_000_300_200), now: now)
            try capture.accept(report(reported: 1_700_000_400_000, observed: 1_700_000_400_200), now: now)
            check("连续四条接受且最新为末条", capture.count == 5
                  && capture.latest?.reportedAt == Date(timeIntervalSince1970: 1_700_000_400)
                  && capture.latest?.observedAt == Date(timeIntervalSince1970: 1_700_000_400.2))
        } catch { check("连续四条接受且最新为末条", false) }

        /// 断言一条被拒绝且 latest/count 均不变。
        func reject(_ label: String, _ data: Data, _ expected: Error) {
            let beforeCount = capture.count
            let beforeReported = capture.latest?.reportedAt
            do {
                try capture.accept(data, now: now)
                failed += 1
                print("FAIL: \(label)（应被拒绝）")
            } catch {
                if sameError(error, expected), capture.count == beforeCount,
                   capture.latest?.reportedAt == beforeReported {
                    passed += 1
                } else {
                    failed += 1
                    print("FAIL: \(label) 错误或状态被污染：\(error)")
                }
            }
        }

        // 顺序与一致性拒绝。
        reject("重复同一条拒绝", report(reported: 1_700_000_400_000, observed: 1_700_000_400_200),
               LocalCaptureError.reportedNotIncreasing)
        reject("倒序（早于最新）拒绝", report(reported: 1_700_000_200_000, observed: 1_700_000_200_200),
               LocalCaptureError.reportedNotIncreasing)
        reject("接收时间回退拒绝", report(reported: 1_700_000_400_100, observed: 1_700_000_400_150),
               LocalCaptureError.observedRegressed)
        reject("设备 ID 改变拒绝", report(device: "fedcba9876543210fedcba9876543210",
                                          reported: 1_700_000_500_000, observed: 1_700_000_500_200),
               LocalCaptureError.deviceChanged)
        reject("平台改变拒绝", report(platform: "linux", reported: 1_700_000_500_000, observed: 1_700_000_500_200),
               LocalCaptureError.platformChanged)
        reject("架构改变拒绝", report(architecture: "amd64", reported: 1_700_000_500_000, observed: 1_700_000_500_200),
               LocalCaptureError.architectureChanged)

        // 非法字段：复用 StatusSnapshot.parse 的全部拒绝路径。
        reject("非 JSON 拒绝", Data("not json".utf8), SnapshotError.notJSON)
        reject("顶层数组拒绝", Data("[1,2]".utf8), SnapshotError.notObject)
        reject("缺少字段拒绝", Data(#"{"device_id":"\#(id)","platform":"darwin"}"#.utf8),
               SnapshotError.missingFields(["architecture", "reported_ms", "observed_ms"]))
        reject("未知字段拒绝", Data(#"{"device_id":"\#(id)","platform":"darwin","architecture":"arm64","reported_ms":1700000500000,"observed_ms":1700000500200,"online":true}"#.utf8),
               SnapshotError.unknownFields(["online"]))
        reject("字段类型错误拒绝", Data(#"{"device_id":"\#(id)","platform":3,"architecture":"arm64","reported_ms":10,"observed_ms":20}"#.utf8),
               SnapshotError.fieldType(field: "platform", expected: "字符串"))
        reject("ID 非小写十六进制拒绝", report(device: "0123456789ABCDEF0123456789ABCDEF",
                                                reported: 1_700_000_500_000, observed: 1_700_000_500_200),
               SnapshotError.deviceIDCharacters)
        reject("platform 取值非法拒绝", report(platform: "Darwin", reported: 1_700_000_500_000, observed: 1_700_000_500_200),
               SnapshotError.platformValue("Darwin"))
        reject("reported_ms 非正拒绝", report(reported: 0, observed: 1_700_000_000_000),
               SnapshotError.reportedNotPositive)
        reject("单条 observed 早于 reported 拒绝", report(reported: 1_700_000_500_300, observed: 1_700_000_500_100),
               SnapshotError.observedBeforeReported)
        reject("observed 晚于当前时间拒绝", report(reported: 1_700_000_500_000, observed: 1_900_000_000_001),
               SnapshotError.observedInFuture)
        reject("超过 64 KiB 拒绝", Data(repeating: 0x20, count: 65537),
               SnapshotError.tooLarge(bytes: 65537))

        // 拒绝后不污染状态，且后续正常条目仍可更新。
        check("全部拒绝后状态未污染", capture.count == 5
              && capture.latest?.reportedAt == Date(timeIntervalSince1970: 1_700_000_400))
        do {
            try capture.accept(report(reported: 1_700_000_600_000, observed: 1_700_000_600_200), now: now)
            check("拒绝后正常更新", capture.count == 6
                  && capture.latest?.reportedAt == Date(timeIntervalSince1970: 1_700_000_600))
        } catch { check("拒绝后正常更新", false) }

        if failed > 0 { exit(1) }
        print("PASS: LocalCapture accept, rejects and recovery (\(passed) checks)")
    }
}
