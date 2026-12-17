import Foundation
import CryptoKit

/// 离线恢复封存与解封错误；错误自带中文说明。
/// 恢复码仅用于本地解封，不是身份凭证，也不涉及联网。
enum RecoveryError: Error, Equatable, LocalizedError {
    /// 封存或输入超过 8 MiB 上限
    case tooLarge(bytes: Int)
    /// 封存结构损坏（长度或内容不符）
    case malformed
    /// 版本头不符
    case unsupportedVersion
    /// 恢复码不是标准 Base64 的 32 字节密钥
    case invalidCode
    /// 认证失败：恢复码错误或封存被篡改（AES-GCM 无法区分两者）
    case tampered
    /// 创建时间晚于解封时刻
    case createdInFuture
    /// 创建时间距今超过 30 天
    case expired

    var errorDescription: String? {
        switch self {
        case .tooLarge(let bytes):
            return "恢复封存 \(bytes) 字节，超过 8388608 字节上限。"
        case .malformed:
            return "恢复封存结构无效或已损坏。"
        case .unsupportedVersion:
            return "恢复封存版本不受支持。"
        case .invalidCode:
            return "恢复码应为标准 Base64 的 32 字节密钥。"
        case .tampered:
            return "验证失败：恢复码错误或封存内容被篡改。"
        case .createdInFuture:
            return "时间顺序错误：封存创建时间晚于当前时间。"
        case .expired:
            return "恢复封存已超过 30 天有效期。"
        }
    }
}

/// R08 管理清单离线恢复：把本地记录封存为一段密文与一个独立恢复码。
/// 每次封存都生成全新随机 256 位密钥，仅以标准 Base64 恢复码形式单独
/// 返回；数据用 AES-GCM 加密，固定版本头同时参与认证，创建时间放在
/// 密文中。纯 Foundation + CryptoKit，不读写文件、不涉及 UI 与网络。
enum Recovery {
    /// 封存上限 8 MiB。
    static let maxArchiveBytes = 8 * 1024 * 1024
    /// 有效期 30 天。
    static let maxAge: TimeInterval = 30 * 24 * 3600
    /// 固定版本头：明文前缀并作为 AES-GCM 附加认证数据。
    static let header = Data("nps-recovery-v1".utf8)
    /// AES-GCM combined 最小长度：12 字节随机数 + 16 字节认证标签。
    private static let minimumSealedBytes = 12 + 16

    /// 密文内 envelope：创建时间与记录本身都在认证范围内。
    private struct Envelope: Codable {
        let createdMS: Int64
        let rows: [LocalRecord]
        enum CodingKeys: String, CodingKey {
            case createdMS = "created_ms"
            case rows
        }
    }

    /// 封存一组本地记录。返回密文封存与独立的标准 Base64 恢复码；
    /// 密钥不落盘、不复用，封存超过 8 MiB 时抛错。
    static func seal(_ rows: [LocalRecord], now: Date) throws -> (archive: Data, code: String) {
        let envelope = Envelope(createdMS: Int64(now.timeIntervalSince1970 * 1000), rows: rows)
        let plain = try JSONEncoder().encode(envelope)
        let key = SymmetricKey(size: .bits256)
        let sealed = try AES.GCM.seal(plain, using: key, authenticating: header)
        guard let combined = sealed.combined else { throw RecoveryError.malformed }
        let archive = header + combined
        guard archive.count <= maxArchiveBytes else {
            throw RecoveryError.tooLarge(bytes: archive.count)
        }
        let code = key.withUnsafeBytes { raw in Data(raw) }.base64EncodedString()
        return (archive, code)
    }

    /// 用恢复码解封并返回原始记录。拒绝超过 8 MiB、版本不符、结构损坏、
    /// 非法恢复码、认证失败（错误码或篡改）、创建时间在未来或超过 30 天。
    static func open(_ archive: Data, code: String, now: Date) throws -> [LocalRecord] {
        guard archive.count <= maxArchiveBytes else { throw RecoveryError.tooLarge(bytes: archive.count) }
        guard archive.count >= header.count + minimumSealedBytes else { throw RecoveryError.malformed }
        guard Data(archive.prefix(header.count)) == header else { throw RecoveryError.unsupportedVersion }
        guard let rawKey = Data(base64Encoded: code), rawKey.base64EncodedString() == code,
              rawKey.count == 32 else { throw RecoveryError.invalidCode }
        guard let sealed = try? AES.GCM.SealedBox(combined: Data(archive.dropFirst(header.count))) else {
            throw RecoveryError.malformed
        }
        guard let plain = try? AES.GCM.open(sealed, using: SymmetricKey(data: rawKey),
                                            authenticating: header) else {
            throw RecoveryError.tampered
        }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: plain) else {
            throw RecoveryError.malformed
        }
        let created = Double(envelope.createdMS) / 1000
        guard created <= now.timeIntervalSince1970 else { throw RecoveryError.createdInFuture }
        guard now.timeIntervalSince1970 - created <= maxAge else { throw RecoveryError.expired }
        return envelope.rows
    }
}
