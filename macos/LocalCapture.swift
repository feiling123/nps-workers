import Foundation

/// R05 本机前台采集错误：违反同一设备、平台架构一致或时间顺序约定。
/// 抛出后采集状态保持不变，不产生部分更新。
enum LocalCaptureError: Error, Equatable, LocalizedError {
    /// 与已接受快照不是同一设备
    case deviceChanged
    /// 平台与已接受快照不一致
    case platformChanged
    /// 架构与已接受快照不一致
    case architectureChanged
    /// 上报时间未严格递增（相等或回退）
    case reportedNotIncreasing
    /// 接收时间早于已接受快照的接收时间
    case observedRegressed

    var errorDescription: String? {
        switch self {
        case .deviceChanged:
            return "采集错误：与上一条快照不是同一设备。"
        case .platformChanged:
            return "采集错误：平台与上一条快照不一致。"
        case .architectureChanged:
            return "采集错误：架构与上一条快照不一致。"
        case .reportedNotIncreasing:
            return "时间顺序错误：reported_ms 必须严格递增。"
        case .observedRegressed:
            return "时间顺序错误：observed_ms 不得早于上一条快照。"
        }
    }
}

/// R05 本机前台采集：父进程经单向匿名管道逐条接收子进程输出的
/// 单条五字段只读快照，仅在内存保留最新一条与累计条数。
/// 纯 Foundation，无 UI、无网络、无持久化、无常驻；数据为本次前台采集
/// 样本，不代表设备在线。任何失败都不改变 latest 与 count。
struct LocalCapture {
    /// 已接受的最新快照；尚未接受任何条目时为 nil。
    private(set) var latest: StatusSnapshot? = nil
    /// 成功接受的快照条数。
    private(set) var count: Int = 0

    /// 接收一条快照：先复用 StatusSnapshot.parse 完成全部字段、格式与
    /// 时间校验，再核对与上一条同一设备、平台架构一致、reportedAt 严格
    /// 递增且 observedAt 不回退。全部通过才更新状态并使 count 加一。
    mutating func accept(_ data: Data, now: Date) throws {
        let incoming = try StatusSnapshot.parse(data, now: now)
        if let previous = latest {
            guard incoming.deviceID == previous.deviceID else { throw LocalCaptureError.deviceChanged }
            guard incoming.platform == previous.platform else { throw LocalCaptureError.platformChanged }
            guard incoming.architecture == previous.architecture else { throw LocalCaptureError.architectureChanged }
            guard incoming.reportedAt > previous.reportedAt else { throw LocalCaptureError.reportedNotIncreasing }
            guard incoming.observedAt >= previous.observedAt else { throw LocalCaptureError.observedRegressed }
        }
        latest = incoming
        count += 1
    }
}
