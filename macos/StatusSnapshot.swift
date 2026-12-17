import Foundation

/// 本地状态报告解析失败的具体原因；`errorDescription` 提供精确中文提示。
/// 解析为只读操作：抛出任何错误即代表整份快照无效，不返回部分数据。
/// 本地记录未核验来源，不代表设备当前在线。
enum SnapshotError: Error, Equatable, LocalizedError {
    /// 数据超过 64 KiB 上限
    case tooLarge(bytes: Int)
    /// 不是合法的 JSON 文本
    case notJSON
    /// JSON 顶层不是对象
    case notObject
    /// 缺少约定字段
    case missingFields([String])
    /// 出现约定之外的字段
    case unknownFields([String])
    /// 字段类型不符
    case fieldType(field: String, expected: String)
    /// device_id 长度不是 32 位
    case deviceIDLength(Int)
    /// device_id 含非小写十六进制字符
    case deviceIDCharacters
    /// platform 取值非法
    case platformValue(String)
    /// architecture 取值非法
    case architectureValue(String)
    /// reported_ms 非正数
    case reportedNotPositive
    /// 上报时间晚于接收时间
    case observedBeforeReported
    /// 接收时间晚于当前时间
    case observedInFuture

    var errorDescription: String? {
        switch self {
        case .tooLarge(let bytes):
            return "无效快照：数据 \(bytes) 字节，超过 65536 字节上限。"
        case .notJSON:
            return "无效快照：不是合法的 JSON 文本。"
        case .notObject:
            return "无效快照：JSON 顶层必须是对象。"
        case .missingFields(let fields):
            return "无效快照：缺少字段 \(fields.joined(separator: "、"))。"
        case .unknownFields(let fields):
            return "无效快照：存在未知字段 \(fields.joined(separator: "、"))。"
        case .fieldType(let field, let expected):
            return "字段类型不符：\(field) 应为\(expected)。"
        case .deviceIDLength(let count):
            return "格式错误：device_id 应为 32 位小写十六进制，实际 \(count) 位。"
        case .deviceIDCharacters:
            return "格式错误：device_id 含非小写十六进制字符。"
        case .platformValue(let value):
            return "格式错误：platform 应为 darwin、linux 或 windows，实际为 \(value)。"
        case .architectureValue(let value):
            return "格式错误：architecture 应为 arm64 或 amd64，实际为 \(value)。"
        case .reportedNotPositive:
            return "时间顺序错误：reported_ms 必须为正整数。"
        case .observedBeforeReported:
            return "时间顺序错误：observed_ms 不得早于 reported_ms。"
        case .observedInFuture:
            return "时间顺序错误：observed_ms 晚于当前时间。"
        }
    }
}

/// 两份本地快照的只读对比结论。只描述两份文件的内容关系，
/// 不代表设备当前在线，也不触发任何写入或联网。
struct SnapshotComparison: Equatable {
    /// 第二份报告相对第一份的判定。
    enum Verdict: Equatable {
        /// 两份报告来自不同设备，无法比较
        case differentDevice
        /// 第二份上报时间更晚
        case secondNewer
        /// 第二份上报时间更早
        case secondOlder
        /// 上报时间与全部内容完全一致
        case identical
        /// 上报时间相同但平台、架构或接收时间不一致
        case conflicting
    }
    let verdict: Verdict
    /// 平台是否变化（不同设备时无意义，恒为 false）
    let platformChanged: Bool
    /// 架构是否变化（不同设备时无意义，恒为 false）
    let architectureChanged: Bool
}

struct StatusSnapshot {
    static let maxBytes = 64 * 1024
    static let validPlatforms = ["darwin", "linux", "windows"]
    static let validArchitectures = ["arm64", "amd64"]

    let deviceID: String
    let platform: String
    let architecture: String
    let reportedAt: Date
    let observedAt: Date

    /// 只读解析本地报告：不联网、不写文件。任何不符合共享约定的情况
    /// （无效快照、字段类型不符、时间顺序、格式错误）都会抛出带中文提示的
    /// SnapshotError，便于界面逐条展示。
    static func parse(_ data: Data, now: Date) throws -> StatusSnapshot {
        guard data.count <= maxBytes else { throw SnapshotError.tooLarge(bytes: data.count) }
        let root: Any
        do { root = try JSONSerialization.jsonObject(with: data) }
        catch { throw SnapshotError.notJSON }
        guard let body = root as? [String: Any] else { throw SnapshotError.notObject }

        let present = Set(body.keys)
        let missing = requiredFields.filter { !present.contains($0) }
        guard missing.isEmpty else { throw SnapshotError.missingFields(missing) }
        let unknown = present.subtracting(requiredFields).sorted()
        guard unknown.isEmpty else { throw SnapshotError.unknownFields(unknown) }

        guard let deviceID = body["device_id"] as? String else {
            throw SnapshotError.fieldType(field: "device_id", expected: "字符串")
        }
        guard let platform = body["platform"] as? String else {
            throw SnapshotError.fieldType(field: "platform", expected: "字符串")
        }
        guard let architecture = body["architecture"] as? String else {
            throw SnapshotError.fieldType(field: "architecture", expected: "字符串")
        }
        let reportedMS = try milliseconds(body["reported_ms"], field: "reported_ms")
        let observedMS = try milliseconds(body["observed_ms"], field: "observed_ms")

        guard deviceID.utf8.count == 32 else {
            throw SnapshotError.deviceIDLength(deviceID.utf8.count)
        }
        guard deviceID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw SnapshotError.deviceIDCharacters
        }
        guard validPlatforms.contains(platform) else { throw SnapshotError.platformValue(platform) }
        guard validArchitectures.contains(architecture) else {
            throw SnapshotError.architectureValue(architecture)
        }
        guard reportedMS > 0 else { throw SnapshotError.reportedNotPositive }
        guard observedMS >= reportedMS else { throw SnapshotError.observedBeforeReported }
        guard Double(observedMS) <= now.timeIntervalSince1970 * 1000 else {
            throw SnapshotError.observedInFuture
        }
        return StatusSnapshot(deviceID: deviceID, platform: platform, architecture: architecture,
                              reportedAt: Date(timeIntervalSince1970: Double(reportedMS) / 1000),
                              observedAt: Date(timeIntervalSince1970: Double(observedMS) / 1000))
    }

    /// 只读对比两份快照（纯函数）：仅同一设备可比较，不同设备返回 differentDevice。
    /// 以 reported_ms 判定较新/较旧；上报时间相同时，仅当平台、架构与 observed_ms
    /// 全部一致才判为相同，任何差异都视为同时间内容冲突。平台与架构变化单独标记。
    static func compare(first: StatusSnapshot, second: StatusSnapshot) -> SnapshotComparison {
        guard first.deviceID == second.deviceID else {
            return SnapshotComparison(verdict: .differentDevice, platformChanged: false, architectureChanged: false)
        }
        let platformChanged = first.platform != second.platform
        let architectureChanged = first.architecture != second.architecture
        let verdict: SnapshotComparison.Verdict
        if second.reportedAt > first.reportedAt {
            verdict = .secondNewer
        } else if second.reportedAt < first.reportedAt {
            verdict = .secondOlder
        } else if platformChanged || architectureChanged || first.observedAt != second.observedAt {
            verdict = .conflicting
        } else {
            verdict = .identical
        }
        return SnapshotComparison(verdict: verdict, platformChanged: platformChanged, architectureChanged: architectureChanged)
    }

    private static let requiredFields = ["device_id", "platform", "architecture", "reported_ms", "observed_ms"]
    private static let millisecondDescription = "整数（UTC 毫秒）"

    /// 毫秒字段必须是可精确表示的 64 位整数；null、布尔、字符串、小数或溢出
    /// 均按字段类型不符拒绝，并指明具体字段。
    private static func milliseconds(_ value: Any?, field: String) throws -> Int64 {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              let millis = Int64(exactly: number.doubleValue) else {
            throw SnapshotError.fieldType(field: field, expected: millisecondDescription)
        }
        return millis
    }
}
