import Foundation

/// 管理列表快照（R12B）：字段名与类型同看板 JSON 的 snake_case 一致，Decodable 自动合成。
struct AdminSnapshot: Decodable {
    struct Sides: Decodable {
        let npc: Bool
        let mac: Bool
    }

    struct Device: Decodable {
        let record_id: String
        let device_id: String
        let name: String
        let created_ms: Int64
        let revision: Int64
        let revoked: Bool
        let online: Bool
        let last_seen_ms: Int64
        let sides: Sides
    }

    let now_ms: Int64
    let devices: [Device]

    private static let topKeys: Set<String> = ["now_ms", "devices"]
    private static let deviceKeys: Set<String> =
        ["record_id", "device_id", "name", "created_ms", "revision", "revoked", "online", "last_seen_ms", "sides"]
    private static let sideKeys: Set<String> = ["npc", "mac"]
    private static let hex32 = CharacterSet(charactersIn: "0123456789abcdef")

    /// 严格解析：先用 JSONSerialization 比对三层字段名（杜绝额外字段），
    /// 再用 JSONDecoder 解码并校验看板约束；错误均为固定文案，不回显任何原文。
    static func parse(_ data: Data) throws -> AdminSnapshot {
        if let top = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
            try checkKeys(top, topKeys)
            for item in (top["devices"] as? [Any]) ?? [] {
                if let device = item as? [String: Any] {
                    try checkKeys(device, deviceKeys)
                    if let sides = device["sides"] as? [String: Any] {
                        try checkKeys(sides, sideKeys)
                    }
                }
            }
        }
        let snapshot = try JSONDecoder().decode(AdminSnapshot.self, from: data)
        try snapshot.checkValues()
        return snapshot
    }

    private static func checkKeys(_ object: [String: Any], _ allowed: Set<String>) throws {
        for key in object.keys where !allowed.contains(key) {
            throw invalid("管理快照存在未定义字段")
        }
    }

    private static func invalid(_ rule: String) -> DecodingError {
        DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: rule))
    }

    private static func isHex32(_ value: String) -> Bool {
        let scalars = Array(value.unicodeScalars)
        return scalars.count == 32 && scalars.allSatisfy { hex32.contains($0) }
    }

    private static func nameIsValid(_ name: String) -> Bool {
        let scalars = Array(name.unicodeScalars)
        guard scalars.allSatisfy({ $0.properties.generalCategory != .control }) else { return false }
        return (1...64).contains(scalars.count) && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func checkValues() throws {
        guard now_ms > 0 else { throw Self.invalid("now_ms 必须为正数") }
        guard devices.count <= 30 else { throw Self.invalid("设备数量不得超过 30") }
        var recordIds = Set<String>()
        var deviceIds = Set<String>()
        for device in devices {
            guard (1...9_007_199_254_740_991).contains(device.revision) else {
                throw Self.invalid("设备版本无效")
            }
            guard Self.isHex32(device.record_id), Self.isHex32(device.device_id) else {
                throw Self.invalid("record_id 与 device_id 须为 32 位小写 hex")
            }
            guard recordIds.insert(device.record_id).inserted, deviceIds.insert(device.device_id).inserted else {
                throw Self.invalid("record_id 或 device_id 重复")
            }
            guard Self.nameIsValid(device.name) else {
                throw Self.invalid("name 去空白后须为 1..64 个 Unicode 标量且无控制字符")
            }
            guard device.created_ms > 0, device.created_ms <= now_ms,
                device.last_seen_ms >= 0, device.last_seen_ms <= now_ms else {
                throw Self.invalid("时间字段须非负、created_ms 为正、且不晚于 now_ms")
            }
            guard device.online == device.sides.npc else { throw Self.invalid("online 必须等于 sides.npc") }
            if device.revoked, device.online || device.sides.mac { throw Self.invalid("已撤销设备不得在线") }
            if device.online, device.last_seen_ms <= 0 { throw Self.invalid("在线设备 last_seen_ms 必须为正") }
        }
    }
}
