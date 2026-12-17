import Foundation

/// R03 验收工具：核验两批本地合成快照（输入与输出两个 JSON 文件）是否符合
/// 本轮契约。只读本地文件，不联网、不写文件、不修改产品代码。坏输入以
/// 非零退出码加一行简短错误结束，不会崩溃。全部数据为合成测试样本，
/// 不代表任何设备在线。
///
/// 用法：batch-tests <输入文件> <输出文件>
/// 契约：输入为恰好 30 份四字段原始报告的 JSON 数组，device_id 为整数
/// 1…30 各自格式化的 32 位小写十六进制且顺序递增；输出为同序 30 个对象的
/// 数组，每个对象只有 before、after，分别为同一 ID 的五字段只读快照；
/// before.reported_ms 比原始值少 1 毫秒，after.reported_ms 等于原始值，
/// observed_ms 均为本轮同一本地参考时间；平台架构不变。
@main
struct BatchTests {
    static let expectedCount = 30

    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count == 3 else {
            emit("用法：batch-tests <输入文件> <输出文件>")
            exit(2)
        }
        verify(inputPath: arguments[1], outputPath: arguments[2])
    }

    // MARK: 契约核验

    static func verify(inputPath: String, outputPath: String) {
        let input = load(inputPath, label: "输入")
        let output = load(outputPath, label: "输出")
        guard input.count == expectedCount else {
            fail("输入应恰好 \(expectedCount) 份原始报告，实际 \(input.count) 份。")
        }
        guard output.count == expectedCount else {
            fail("输出应恰好 \(expectedCount) 对快照，实际 \(output.count) 对。")
        }

        var passed = 0
        var failed = 0
        func check(_ label: String, _ condition: @autoclosure () -> Bool) {
            if condition() { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
        }

        var snapshots: [(before: StatusSnapshot, after: StatusSnapshot)?] =
            Array(repeating: nil, count: expectedCount)
        for index in 0..<expectedCount {
            let ordinal = index + 1
            let expectedID = hexID(ordinal)

            // 输入：恰好四个原始字段，标识为序号十六进制，平台架构与时间符合共享约定。
            var originMS: Int64 = 0
            var rawPlatform = ""
            var rawArchitecture = ""
            if let report = input[index] as? [String: Any],
               Set(report.keys) == ["device_id", "platform", "architecture", "reported_ms"],
               let id = report["device_id"] as? String, id == expectedID,
               let platform = report["platform"] as? String,
               StatusSnapshot.validPlatforms.contains(platform),
               let architecture = report["architecture"] as? String,
               StatusSnapshot.validArchitectures.contains(architecture),
               let reported = exactMilliseconds(report["reported_ms"]), reported > 0 {
                originMS = reported
                rawPlatform = platform
                rawArchitecture = architecture
                check("输入第 \(ordinal) 份为四字段原始报告", true)
            } else {
                check("输入第 \(ordinal) 份为四字段原始报告", false)
            }

            // 输出：每个对象只有 before、after，两份都交给现有解析器完整校验。
            if let pair = output[index] as? [String: Any],
               Set(pair.keys) == ["before", "after"],
               let before = parseFragment(pair["before"]),
               let after = parseFragment(pair["after"]) {
                snapshots[index] = (before, after)
                check("输出第 \(ordinal) 对仅含 before、after 且通过快照校验", true)

                if originMS > 0 {
                    let beforeMS = milliseconds(of: before.reportedAt)
                    let afterMS = milliseconds(of: after.reportedAt)
                    check("第 \(ordinal) 对跨文件一致（同 ID、平台架构不变、before=原始-1、after=原始、observed 相同）",
                          before.deviceID == expectedID && after.deviceID == expectedID
                          && before.platform == rawPlatform && after.platform == rawPlatform
                          && before.architecture == rawArchitecture && after.architecture == rawArchitecture
                          && beforeMS == originMS - 1 && afterMS == originMS
                          && milliseconds(of: before.observedAt) == milliseconds(of: after.observedAt))
                    check("第 \(ordinal) 对顺序为 after 比 before 新 1 毫秒且无平台架构变化",
                          StatusSnapshot.compare(first: before, second: after)
                            == SnapshotComparison(verdict: .secondNewer, platformChanged: false, architectureChanged: false))
                    check("交换两份报告后第二份应较旧",
                          StatusSnapshot.compare(first: after, second: before)
                            == SnapshotComparison(verdict: .secondOlder, platformChanged: false, architectureChanged: false))
                }
            } else {
                check("输出第 \(ordinal) 对仅含 before、after 且通过快照校验", false)
            }
        }

        // 不同 ID 不可比较：相邻 29 对与首尾一对都应拒绝。
        for index in 0..<(expectedCount - 1) {
            if let current = snapshots[index], let next = snapshots[index + 1] {
                check("第 \(index + 1) 与第 \(index + 2) 份不同设备不可比较",
                      StatusSnapshot.compare(first: current.before, second: next.after)
                        == SnapshotComparison(verdict: .differentDevice, platformChanged: false, architectureChanged: false))
            }
        }
        let parsed = snapshots.compactMap { $0 }
        if let firstPair = parsed.first, let lastPair = parsed.last {
            check("第 1 与第 30 份不同设备不可比较",
                  StatusSnapshot.compare(first: firstPair.before, second: lastPair.after)
                    == SnapshotComparison(verdict: .differentDevice, platformChanged: false, architectureChanged: false))
        }

        // observed_ms 均为本轮同一本地参考时间。
        var observedValues: [Int64] = []
        for pair in parsed {
            observedValues.append(milliseconds(of: pair.before.observedAt))
            observedValues.append(milliseconds(of: pair.after.observedAt))
        }
        check("全部 60 份 observed_ms 为同一本地参考时间",
              observedValues.count == 2 * expectedCount && Set(observedValues).count == 1)

        if failed > 0 { exit(1) }
        print("PASS: batch contract, cross-file fields and ordering (\(passed) checks)")
    }

    // MARK: 辅助

    /// 整数序号 → 32 位小写十六进制标识（零填充，与契约的导出规则一致）。
    static func hexID(_ ordinal: Int) -> String {
        let hex = String(ordinal, radix: 16)
        return String(repeating: "0", count: 32 - hex.count) + hex
    }

    /// 重新序列化输出片段并交给现有 StatusSnapshot.parse 完整校验；
    /// 任何形状、字段、类型、格式或时间顺序问题都返回 nil。
    private static func parseFragment(_ value: Any?) -> StatusSnapshot? {
        guard let value = value, JSONSerialization.isValidJSONObject(value) else { return nil }
        do {
            return try StatusSnapshot.parse(try JSONSerialization.data(withJSONObject: value), now: Date())
        } catch { return nil }
    }

    /// 毫秒字段必须是可精确表示的 64 位整数（与共享约定一致）。
    private static func exactMilliseconds(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              let millis = Int64(exactly: number.doubleValue) else { return nil }
        return millis
    }

    private static func milliseconds(of date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    private static func load(_ path: String, label: String) -> [Any] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            fail("无法读取\(label)文件 \(path)。")
        }
        let root: Any
        do { root = try JSONSerialization.jsonObject(with: data) }
        catch { fail("\(label)不是合法 JSON 文本。") }
        guard let items = root as? [Any] else { fail("\(label)顶层应为 JSON 数组。") }
        return items
    }

    private static func fail(_ reason: String) -> Never {
        emit("错误：\(reason)")
        exit(1)
    }

    private static func emit(_ line: String) {
        var text = line
        if !text.hasSuffix("\n") { text += "\n" }
        if let data = text.data(using: .utf8) { FileHandle.standardError.write(data) }
    }
}
