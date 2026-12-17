import Foundation

/// R10 同机进程监测清单过滤：对已解析的 Presence 快照做只读检索与排序，
/// 供界面展示使用。不涉及网络、持久化或 UI 本身。
enum PresenceFilter {
    /// mode 0：全部设备。
    static let modeAll = 0
    /// mode 1：仅在线设备。
    static let modeOnline = 1
    /// mode 2：仅离线设备。
    static let modeOffline = 2

    /// 按设备 ID、平台或架构做不区分大小写的子串搜索；query 为空串时
    /// 匹配全部。mode 0 全部、1 在线、2 离线，非 0/1/2 视为无效，返回
    /// 空数组（不猜测意图）。结果顺序：在线优先，其次 lastSeenMS 倒序，
    /// 再次 ID 升序。设备 ID 在契约内唯一，排序结果完全确定。
    static func rows(_ snapshot: Presence, query: String, mode: Int) -> [Presence.Device] {
        let wantedOnline: Bool?
        switch mode {
        case modeAll: wantedOnline = nil
        case modeOnline: wantedOnline = true
        case modeOffline: wantedOnline = false
        default: return []
        }
        let needle = query.lowercased()
        return snapshot.devices
            .filter { device in wantedOnline.map { device.online == $0 } ?? true }
            .filter { device in
                needle.isEmpty
                    || device.id.lowercased().contains(needle)
                    || device.platform.lowercased().contains(needle)
                    || device.architecture.lowercased().contains(needle)
            }
            .sorted { first, second in
                if first.online != second.online { return first.online }
                if first.lastSeenMS != second.lastSeenMS { return first.lastSeenMS > second.lastSeenMS }
                return first.id < second.id
            }
    }
}
