import Foundation

/// R09 局域网资产监测清单解析错误；错误自带中文说明。
/// 清单来自本地 Node 父程序的双向 TLS 采集，只含服务端验证后的元数据，
/// 不代表任何远程控制能力，解析也不涉及网络或 UI。
enum PresenceError: Error, Equatable, LocalizedError {
    /// 不是合法的 JSON 文本
    case notJSON
    /// 顶层不是对象
    case notObject
    /// 顶层或设备缺少约定字段
    case missingFields([String])
    /// 顶层或设备出现约定之外的字段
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
    /// 设备数超过 30 台上限
    case tooManyDevices(Int)
    /// device_id 重复
    case duplicateID(String)
    /// now_ms 非正数
    case nowNotPositive
    /// last_seen_ms 非正数
    case lastSeenNotPositive
    /// last_seen_ms 晚于 now_ms
    case lastSeenAfterNow
    /// samples 非正数
    case samplesNotPositive
    /// online 与时间窗口判定不一致
    case onlineMismatch

    var errorDescription: String? {
        switch self {
        case .notJSON:
            return "无效清单：不是合法的 JSON 文本。"
        case .notObject:
            return "无效清单：JSON 顶层必须是对象。"
        case .missingFields(let fields):
            return "无效清单：缺少字段 \(fields.joined(separator: "、"))。"
        case .unknownFields(let fields):
            return "无效清单：存在未知字段 \(fields.joined(separator: "、"))。"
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
        case .tooManyDevices(let count):
            return "无效清单：设备数 \(count) 台，超过 30 台上限。"
        case .duplicateID(let id):
            return "无效清单：device_id 重复（\(id)）。"
        case .nowNotPositive:
            return "时间错误：now_ms 必须为正整数。"
        case .lastSeenNotPositive:
            return "时间错误：last_seen_ms 必须为正整数。"
        case .lastSeenAfterNow:
            return "时间错误：last_seen_ms 晚于 now_ms。"
        case .samplesNotPositive:
            return "数值错误：samples 必须为正整数。"
        case .onlineMismatch:
            return "一致性错误：online 与 15 秒在线窗口判定不符。"
        }
    }
}

/// R09 局域网单向资产监测清单（只读解析）。
/// 父程序按 5 秒节奏采集，device_id 为已授权客户端证书 SHA256 前 32 位
/// 小写十六进制；在线判定以服务端时间为准：0 ≤ now_ms - last_seen_ms
/// < 15000 毫秒。解析只做契约校验，不联网、不持久化、不开窗口。
struct Presence {
    /// 在线窗口毫秒数。
    static let onlineWindowMS: Int64 = 15_000
    /// 设备数量上限。
    static let maxDevices = 30
    // Match Number.isSafeInteger on the Worker. A 30-row total also fits Int64.
    private static let maxSafeInteger: Int64 = 9_007_199_254_740_991
    static let validPlatforms = ["darwin", "linux", "windows"]
    static let validArchitectures = ["arm64", "amd64"]

    /// 服务端时间（UTC 毫秒）。
    let nowMS: Int64
    /// 监测到的设备，最多 30 台，ID 互不重复。
    let devices: [Device]

    /// 单台设备的元数据。
    struct Device: Equatable {
        let id: String
        let platform: String
        let architecture: String
        let lastSeenMS: Int64
        let samples: Int
        let online: Bool
    }

    /// 严格解析清单 JSON：恰好 now_ms 与 devices 两个字段；每台设备恰好
    /// 六个字段，ID 为 32 位小写十六进制且不重复，平台架构取值合法，
    /// now_ms 与 last_seen_ms 为正整数且 last_seen_ms 不晚于 now_ms，
    /// samples 为正整数，online 必须与 15 秒窗口判定一致。设备超过 30 台、
    /// 存在额外字段、时间越界或 online 不一致均整体拒绝。
    static func parse(_ data: Data) throws -> Presence {
        let root: Any
        do { root = try JSONSerialization.jsonObject(with: data) }
        catch { throw PresenceError.notJSON }
        guard let body = root as? [String: Any] else { throw PresenceError.notObject }

        let present = Set(body.keys)
        let required: Set<String> = ["now_ms", "devices"]
        let missing = required.subtracting(present).sorted()
        guard missing.isEmpty else { throw PresenceError.missingFields(missing) }
        let unknown = present.subtracting(required).sorted()
        guard unknown.isEmpty else { throw PresenceError.unknownFields(unknown) }

        guard let number = body["now_ms"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              let nowMS = Int64(exactly: number.doubleValue), nowMS <= maxSafeInteger else {
            throw PresenceError.fieldType(field: "now_ms", expected: "整数（UTC 毫秒）")
        }
        guard nowMS > 0 else { throw PresenceError.nowNotPositive }
        guard let items = body["devices"] as? [Any] else {
            throw PresenceError.fieldType(field: "devices", expected: "对象数组")
        }
        guard items.count <= maxDevices else { throw PresenceError.tooManyDevices(items.count) }

        let deviceRequired: Set<String> = ["device_id", "platform", "architecture",
                                           "last_seen_ms", "samples", "online"]
        var devices: [Device] = []
        var seen: Set<String> = []
        for item in items {
            guard let device = item as? [String: Any] else {
                throw PresenceError.fieldType(field: "devices", expected: "对象数组")
            }
            let devicePresent = Set(device.keys)
            let deviceMissing = deviceRequired.subtracting(devicePresent).sorted()
            guard deviceMissing.isEmpty else { throw PresenceError.missingFields(deviceMissing) }
            let deviceUnknown = devicePresent.subtracting(deviceRequired).sorted()
            guard deviceUnknown.isEmpty else { throw PresenceError.unknownFields(deviceUnknown) }

            guard let id = device["device_id"] as? String else {
                throw PresenceError.fieldType(field: "device_id", expected: "字符串")
            }
            guard let platform = device["platform"] as? String else {
                throw PresenceError.fieldType(field: "platform", expected: "字符串")
            }
            guard let architecture = device["architecture"] as? String else {
                throw PresenceError.fieldType(field: "architecture", expected: "字符串")
            }
            guard let lastSeenNumber = device["last_seen_ms"] as? NSNumber,
                  CFGetTypeID(lastSeenNumber) != CFBooleanGetTypeID(),
                  let lastSeenMS = Int64(exactly: lastSeenNumber.doubleValue), lastSeenMS <= maxSafeInteger else {
                throw PresenceError.fieldType(field: "last_seen_ms", expected: "整数（UTC 毫秒）")
            }
            guard let samplesNumber = device["samples"] as? NSNumber,
                  CFGetTypeID(samplesNumber) != CFBooleanGetTypeID(),
                  let samples = Int(exactly: samplesNumber.doubleValue), samples <= maxSafeInteger else {
                throw PresenceError.fieldType(field: "samples", expected: "正整数")
            }
            guard let onlineNumber = device["online"] as? NSNumber,
                  CFGetTypeID(onlineNumber) == CFBooleanGetTypeID() else {
                throw PresenceError.fieldType(field: "online", expected: "布尔")
            }

            guard id.utf8.count == 32 else { throw PresenceError.deviceIDLength(id.utf8.count) }
            guard id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
                throw PresenceError.deviceIDCharacters
            }
            guard validPlatforms.contains(platform) else { throw PresenceError.platformValue(platform) }
            guard validArchitectures.contains(architecture) else {
                throw PresenceError.architectureValue(architecture)
            }
            guard lastSeenMS > 0 else { throw PresenceError.lastSeenNotPositive }
            guard samples > 0 else { throw PresenceError.samplesNotPositive }
            guard lastSeenMS <= nowMS else { throw PresenceError.lastSeenAfterNow }
            let computed = nowMS - lastSeenMS < onlineWindowMS
            guard onlineNumber.boolValue == computed else { throw PresenceError.onlineMismatch }
            guard !seen.contains(id) else { throw PresenceError.duplicateID(id) }
            seen.insert(id)

            devices.append(Device(id: id, platform: platform, architecture: architecture,
                                  lastSeenMS: lastSeenMS, samples: samples, online: computed))
        }
        return Presence(nowMS: nowMS, devices: devices)
    }
}
