import Foundation
import CryptoKit

/// R08：Recovery 离线封存与解封测试。独立命令行程序，编译需要本文件、
/// macos/Recovery.swift、macos/NotesStore.swift（LocalRecord）与 macos/Asset.swift。
/// 全部密钥与记录为测试内自造临时数据；不读写文件、不联网、不使用真实密钥。
@main
struct RecoveryTests {
    static func main() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        var passed = 0
        var failed = 0

        func check(_ label: String, _ condition: @autoclosure () -> Bool) {
            if condition() { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
        }

        func sameError(_ thrown: Error, _ expected: RecoveryError) -> Bool {
            (thrown as? RecoveryError) == expected
        }

        var rows = [
            LocalRecord(id: UUID(), name: "设备甲", group: "分组一", note: "备注",
                        asset: Asset(fingerprint: String(repeating: "ab", count: 32))),
            LocalRecord(id: UUID(), name: "设备乙", group: "", note: ""),
        ]
        rows[0].asset?.samples.append(.init(platform: "darwin", architecture: "arm64",
                                            reported: base, imported: base))

        // 正常路径：封存、恢复码格式、解封还原。
        let sealed1 = try! Recovery.seal(rows, now: base)
        check("恢复码为标准 Base64 32 字节", { () -> Bool in
            guard let raw = Data(base64Encoded: sealed1.code) else { return false }
            return raw.count == 32 && raw.base64EncodedString() == sealed1.code && sealed1.code.count == 44
        }())
        check("封存带版本头", Data(sealed1.archive.prefix(Recovery.header.count)) == Recovery.header)
        do {
            let restored = try Recovery.open(sealed1.archive, code: sealed1.code, now: base.addingTimeInterval(60))
            check("正常解封还原记录", restored == rows)
        } catch { check("正常解封还原记录", false) }
        let sealed2 = try! Recovery.seal(rows, now: base)
        check("每次封存全新密钥", sealed1.code != sealed2.code && sealed1.archive != sealed2.archive)

        /// 断言一条被拒绝并给出指定错误。
        func reject(_ label: String, _ archive: Data, _ code: String, now: Date, _ expected: RecoveryError) {
            do {
                _ = try Recovery.open(archive, code: code, now: now)
                failed += 1
                print("FAIL: \(label)（应被拒绝）")
            } catch {
                if sameError(error, expected) { passed += 1 }
                else { failed += 1; print("FAIL: \(label) 错误不符：\(error)") }
            }
        }

        // 错误恢复码与篡改。
        let wrongKey = SymmetricKey(size: .bits256)
        let wrongCode = wrongKey.withUnsafeBytes { Data($0) }.base64EncodedString()
        reject("错误恢复码拒绝", sealed1.archive, wrongCode, now: base.addingTimeInterval(60), .tampered)
        var flipped = sealed1.archive
        flipped[flipped.count - 1] ^= 0xFF
        reject("密文篡改拒绝", flipped, sealed1.code, now: base.addingTimeInterval(60), .tampered)
        var otherHeader = sealed1.archive
        otherHeader[0] ^= 0x01
        reject("版本头篡改拒绝", otherHeader, sealed1.code, now: base.addingTimeInterval(60), .unsupportedVersion)
        reject("非 Base64 恢复码拒绝", sealed1.archive, "!!not-base-code!!", now: base.addingTimeInterval(60), .invalidCode)
        let shortKey = Data((0..<31).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
        reject("31 字节恢复码拒绝", sealed1.archive, shortKey, now: base.addingTimeInterval(60), .invalidCode)
        reject("去填充恢复码拒绝", sealed1.archive, String(sealed1.code.dropLast()), now: base.addingTimeInterval(60), .invalidCode)

        // 结构与大小。
        reject("过短封存拒绝", Data("junk".utf8), sealed1.code, now: base.addingTimeInterval(60), .malformed)
        reject("超 8 MiB 拒绝", Data(repeating: 0x41, count: Recovery.maxArchiveBytes + 1),
               sealed1.code, now: base.addingTimeInterval(60), .tooLarge(bytes: Recovery.maxArchiveBytes + 1))
        let junkKey = SymmetricKey(data: Data(base64Encoded: sealed1.code)!)
        let junkSealed = try! AES.GCM.seal(Data("junk".utf8), using: junkKey, authenticating: Recovery.header)
        reject("解密后非封存内容拒绝", Recovery.header + (junkSealed.combined ?? Data()), sealed1.code,
               now: base.addingTimeInterval(60), .malformed)

        // 时间限制：未来与超过 30 天。
        reject("创建时间在未来拒绝", sealed1.archive, sealed1.code, now: base.addingTimeInterval(-1), .createdInFuture)
        reject("超过 30 天拒绝", sealed1.archive, sealed1.code,
               now: base.addingTimeInterval(Recovery.maxAge + 1), .expired)
        do {
            let restored = try Recovery.open(sealed1.archive, code: sealed1.code,
                                             now: base.addingTimeInterval(Recovery.maxAge))
            check("恰满 30 天仍可解封", restored == rows)
        } catch { check("恰满 30 天仍可解封", false) }

        var huge = rows[1]
        huge.note = String(repeating: "z", count: Recovery.maxArchiveBytes)
        do {
            _ = try Recovery.seal([huge], now: base)
            check("拒绝过大恢复包", false)
        } catch RecoveryError.tooLarge { check("拒绝过大恢复包", true) }
          catch { check("拒绝过大恢复包", false) }
        if failed > 0 { exit(1) }
        print("PASS: recovery seal, open and rejects (\(passed) checks)")
    }
}
