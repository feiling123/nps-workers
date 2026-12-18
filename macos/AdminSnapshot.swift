import Darwin
import Foundation

/// 管理列表快照（R12B）：字段名与类型同看板 JSON 的 snake_case 一致，Decodable 自动合成。
/// R13G：设备可选字段 npc_network（仅当请求带 X-NPS-Device-Network: 1 时服务端才
/// 可能返回；缺失或 null 均解析为 nil），严格校验 IPv4/IPv6 与字段约束。
struct AdminSnapshot: Decodable {
    struct Sides: Decodable {
        let npc: Bool
        let mac: Bool
    }

    /// R13G：自有设备的网络信息（snake_case 同名；asn 为 Int?）。
    struct Network: Decodable, Equatable {
        let ip: String
        let country: String?
        let region: String?
        let city: String?
        let organization: String?
        let asn: Int?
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
        /// R13G：可选网络信息；var + 默认值保持既有构造器可用。
        var npc_network: Network? = nil
    }

    let now_ms: Int64
    let devices: [Device]

    private static let topKeys: Set<String> = ["now_ms", "devices"]
    private static let deviceKeys: Set<String> =
        ["record_id", "device_id", "name", "created_ms", "revision", "revoked", "online", "last_seen_ms", "sides", "npc_network"]
    private static let sideKeys: Set<String> = ["npc", "mac"]
    private static let networkKeys: Set<String> =
        ["ip", "country", "region", "city", "organization", "asn"]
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
                    if let network = device["npc_network"] as? [String: Any] {
                        try checkKeys(network, networkKeys)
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

    /// R13G：npc_network 校验——ip 必为合法 IPv4/IPv6；country 两位大写字母；
    /// region/city ≤128 标量、organization ≤256 标量且均无控制字符；asn 1..4294967295。
    private static func networkIsValid(_ network: Network) -> Bool {
        guard ipIsValid(network.ip) else { return false }
        if let country = network.country {
            let scalars = Array(country.unicodeScalars)
            guard scalars.count == 2, scalars.allSatisfy({ ("A"..."Z").contains($0) }) else { return false }
        }
        if let region = network.region, !textIsValid(region, limit: 128) { return false }
        if let city = network.city, !textIsValid(city, limit: 128) { return false }
        if let organization = network.organization, !textIsValid(organization, limit: 256) { return false }
        if let asn = network.asn, !(1...4_294_967_295).contains(asn) { return false }
        return true
    }

    private static func textIsValid(_ value: String, limit: Int) -> Bool {
        let scalars = Array(value.unicodeScalars)
        return scalars.allSatisfy { $0.properties.generalCategory != .control }
            && scalars.count <= limit
    }

    private static func ipIsValid(_ value: String) -> Bool {
        guard (1...45).contains(value.utf8.count), !value.utf8.contains(0) else { return false }
        var v4 = in_addr()
        var v6 = in6_addr()
        return value.withCString { pointer in
            inet_pton(AF_INET, pointer, &v4) == 1 || inet_pton(AF_INET6, pointer, &v6) == 1
        }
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
            if let network = device.npc_network {
                guard Self.networkIsValid(network) else {
                    throw Self.invalid("npc_network 字段非法（须为合法 IPv4/IPv6 且取值满足约束）")
                }
            }
        }
    }
}
