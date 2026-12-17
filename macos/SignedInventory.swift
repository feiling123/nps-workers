import Foundation
import CryptoKit

/// 离线签名资料解析失败的具体原因；错误自带中文说明。
/// 资料仅证明出自持有对应私钥者，由用户独立核对指纹，不是网络授权。
enum SignedInventoryError: Error, Equatable, LocalizedError {
    /// 数据超过 64 KiB 上限
    case tooLarge(bytes: Int)
    /// 外层不是合法 JSON
    case notJSON
    /// 外层顶层不是对象
    case notObject
    /// 外层或 payload 缺少约定字段
    case missingFields([String])
    /// 外层或 payload 出现约定之外的字段
    case unknownFields([String])
    /// version 不是数字 1
    case versionNotOne
    /// 字段不是标准带填充 Base64 文本
    case malformedBase64(field: String)
    /// public_key 解码后不是 32 字节
    case publicKeyLength(Int)
    /// signature 解码后不是 64 字节
    case signatureLength(Int)
    /// payload 不是合法 JSON
    case payloadNotJSON
    /// payload 顶层不是对象
    case payloadNotObject
    /// 签名与签名内容不匹配
    case signatureMismatch
    /// device_id 与公钥指纹前 16 字节不符
    case deviceIDMismatch

    var errorDescription: String? {
        switch self {
        case .tooLarge(let bytes):
            return "无效资料：数据 \(bytes) 字节，超过 65536 字节上限。"
        case .notJSON:
            return "无效资料：外层不是合法的 JSON 文本。"
        case .notObject:
            return "无效资料：外层顶层必须是对象。"
        case .missingFields(let fields):
            return "无效资料：缺少字段 \(fields.joined(separator: "、"))。"
        case .unknownFields(let fields):
            return "无效资料：存在未知字段 \(fields.joined(separator: "、"))。"
        case .versionNotOne:
            return "无效资料：version 必须为数字 1。"
        case .malformedBase64(let field):
            return "编码错误：\(field) 应为标准带填充 Base64 文本。"
        case .publicKeyLength(let bytes):
            return "编码错误：public_key 应为 32 字节，实际 \(bytes) 字节。"
        case .signatureLength(let bytes):
            return "编码错误：signature 应为 64 字节，实际 \(bytes) 字节。"
        case .payloadNotJSON:
            return "无效资料：payload 不是合法的 JSON 文本。"
        case .payloadNotObject:
            return "无效资料：payload 顶层必须是对象。"
        case .signatureMismatch:
            return "验签失败：签名与资料内容不匹配。"
        case .deviceIDMismatch:
            return "核对失败：device_id 与公钥指纹前 16 字节不符。"
        }
    }
}

/// R07 独立设备离线签名资料：只读解析外层四字段 JSON，验 Ed25519 签名，
/// 核对 device_id 与公钥指纹的关系，并复用 StatusSnapshot.parse 校验
/// 报告字段与时间（observed_ms 为本地解析时刻）。纯 Foundation + CryptoKit，
/// 不联网、不持久化、不开窗口；签名只证明资料来自持有该密钥者，
/// 不代表设备在线，也不是网络授权。
struct SignedInventory {
    static let maxBytes = StatusSnapshot.maxBytes
    /// 签名内容固定前缀：ASCII "nps-inventory-v1" + 一个值为 0 的字节。
    static let signedPrefix = Data("nps-inventory-v1".utf8) + Data([0])

    /// SHA256(公钥原始字节) 全部 32 字节的小写十六进制（64 字符）。
    let fingerprint: String
    /// 加入本地 observed_ms 后通过完整校验的只读快照。
    let snapshot: StatusSnapshot

    static func parse(_ data: Data, now: Date) throws -> SignedInventory {
        guard data.count <= maxBytes else { throw SignedInventoryError.tooLarge(bytes: data.count) }
        let root: Any
        do { root = try JSONSerialization.jsonObject(with: data) }
        catch { throw SignedInventoryError.notJSON }
        guard let body = root as? [String: Any] else { throw SignedInventoryError.notObject }

        let present = Set(body.keys)
        let required: Set<String> = ["version", "public_key", "payload", "signature"]
        let missing = required.subtracting(present).sorted()
        guard missing.isEmpty else { throw SignedInventoryError.missingFields(missing) }
        let unknown = present.subtracting(required).sorted()
        guard unknown.isEmpty else { throw SignedInventoryError.unknownFields(unknown) }

        guard let number = body["version"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              Int64(exactly: number.doubleValue) == 1 else {
            throw SignedInventoryError.versionNotOne
        }
        guard let keyText = body["public_key"] as? String else {
            throw SignedInventoryError.malformedBase64(field: "public_key")
        }
        guard let payloadText = body["payload"] as? String else {
            throw SignedInventoryError.malformedBase64(field: "payload")
        }
        guard let signatureText = body["signature"] as? String else {
            throw SignedInventoryError.malformedBase64(field: "signature")
        }
        let keyRaw = try decodeBase64(keyText, field: "public_key")
        let payloadRaw = try decodeBase64(payloadText, field: "payload")
        let signatureRaw = try decodeBase64(signatureText, field: "signature")
        guard keyRaw.count == 32 else { throw SignedInventoryError.publicKeyLength(keyRaw.count) }
        guard signatureRaw.count == 64 else { throw SignedInventoryError.signatureLength(signatureRaw.count) }

        // 先验签：签名内容 = 固定前缀 + payload 原始字节。
        let key: Curve25519.Signing.PublicKey
        do { key = try Curve25519.Signing.PublicKey(rawRepresentation: keyRaw) }
        catch { throw SignedInventoryError.publicKeyLength(keyRaw.count) }
        guard key.isValidSignature(signatureRaw, for: SignedInventory.signedPrefix + payloadRaw) else {
            throw SignedInventoryError.signatureMismatch
        }

        // 再核 payload：恰好四个原始字段，ID 等于公钥指纹前 16 字节。
        let payloadRoot: Any
        do { payloadRoot = try JSONSerialization.jsonObject(with: payloadRaw) }
        catch { throw SignedInventoryError.payloadNotJSON }
        guard let report = payloadRoot as? [String: Any] else { throw SignedInventoryError.payloadNotObject }
        let payloadPresent = Set(report.keys)
        let payloadRequired: Set<String> = ["device_id", "platform", "architecture", "reported_ms"]
        let payloadMissing = payloadRequired.subtracting(payloadPresent).sorted()
        guard payloadMissing.isEmpty else { throw SignedInventoryError.missingFields(payloadMissing) }
        let payloadUnknown = payloadPresent.subtracting(payloadRequired).sorted()
        guard payloadUnknown.isEmpty else { throw SignedInventoryError.unknownFields(payloadUnknown) }

        let digest = Data(SHA256.hash(data: keyRaw))
        let expectedID = SignedInventory.hex(digest.prefix(16))
        guard let reportedID = report["device_id"] as? String, reportedID == expectedID else {
            throw SignedInventoryError.deviceIDMismatch
        }

        // 本地加入 observed_ms（解析时刻，向下取整避免“晚于当前时间”），
        // 复用 StatusSnapshot.parse 的全部字段、格式与时序校验。
        var full = report
        full["observed_ms"] = Int64(now.timeIntervalSince1970 * 1000)
        let snapshot: StatusSnapshot
        do { snapshot = try StatusSnapshot.parse(try JSONSerialization.data(withJSONObject: full), now: now) }
        catch { throw error }
        return SignedInventory(fingerprint: SignedInventory.hex(digest), snapshot: snapshot)
    }

    /// 严格标准带填充 Base64：解码成功且再编码结果与原文一致。
    private static func decodeBase64(_ text: String, field: String) throws -> Data {
        guard let data = Data(base64Encoded: text), data.base64EncodedString() == text else {
            throw SignedInventoryError.malformedBase64(field: field)
        }
        return data
    }

    private static func hex(_ bytes: Data) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}
