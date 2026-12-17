import Foundation

/// 管理审计（R12C）：字段名与类型同看板 snake_case，仅数据模型；解析严格按看板校验，不回显原文。
struct AdminAudit: Decodable {
    struct Event: Decodable {
        let at_ms: Int64
        let actor: String
        let action: String
        let record_id: String
        let result: String

        /// 展示用：动作中文名；取值固定，不回显原始 JSON 值。
        var actionTitle: String {
            ["create": "新建", "rename": "改名", "rotate": "轮换密钥", "delete": "删除"][action] ?? "未知"
        }

        /// 展示用：结果中文名；取值固定，不回显原始 JSON 值。
        var resultTitle: String {
            ["success": "成功", "stale": "版本冲突", "disabled": "已停用"][result] ?? "未知"
        }

        /// 展示用：UTC 绝对时间（ISO8601，毫秒加 Z 后缀，由 at_ms 精确换算）。
        var utcTime: String {
            let c = Calendar(identifier: .gregorian).dateComponents(
                in: TimeZone(secondsFromGMT: 0)!, from: Date(timeIntervalSince1970: TimeInterval(at_ms / 1000)))
            return String(format: "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ",
                c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!, Int(at_ms % 1000))
        }
    }

    let now_ms: Int64
    let events: [Event]

    private static let hex32 = CharacterSet(charactersIn: "0123456789abcdef"), actions: Set<String> = ["create", "rename", "rotate", "delete"]
    private static let results: Set<String> = ["success", "stale", "disabled"], jsMax: Int64 = 9_007_199_254_740_991, windowMs: Int64 = 2_592_000_000

    static func parse(_ data: Data) throws -> AdminAudit {
        if let top = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
            try checkKeys(top, ["now_ms", "events"])
            for item in (top["events"] as? [Any]) ?? [] {
                if let event = item as? [String: Any] {
                    try checkKeys(event, ["at_ms", "actor", "action", "record_id", "result"])
                }
            }
        }
        let audit = try JSONDecoder().decode(AdminAudit.self, from: data)
        try audit.checkValues()
        return audit
    }

    private static func checkKeys(_ object: [String: Any], _ allowed: Set<String>) throws {
        for key in object.keys where !allowed.contains(key) { throw invalid("审计响应存在未定义字段") }
    }

    private static func invalid(_ rule: String) -> DecodingError {
        DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: rule))
    }

    private func checkValues() throws {
        guard now_ms > 0, now_ms <= Self.jsMax else { throw Self.invalid("now_ms 须为正的 JS 安全整数") }
        guard events.count <= 50 else { throw Self.invalid("事件数量不得超过 50") }
        var previous: Int64 = .max
        for event in events {
            guard event.at_ms > 0, event.at_ms <= now_ms, now_ms - event.at_ms <= Self.windowMs else {
                throw Self.invalid("at_ms 须为正且在最近 30 天内（含边界）")
            }
            guard event.at_ms <= previous else { throw Self.invalid("事件时间须非递增") }
            previous = event.at_ms
            guard event.actor == "owner", Self.actions.contains(event.action), Self.results.contains(event.result) else {
                throw Self.invalid("actor/action/result 取值非法")
            }
            guard event.record_id.unicodeScalars.count == 32, event.record_id.unicodeScalars.allSatisfy({ Self.hex32.contains($0) }) else {
                throw Self.invalid("record_id 须为 32 位小写 hex")
            }
        }
    }
}
