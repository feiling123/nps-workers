import Foundation
import CryptoKit

/// R07：SignedInventory 离线签名资料解析测试。独立命令行程序，编译仅需要
/// 本文件、macos/SignedInventory.swift 与 macos/StatusSnapshot.swift。
/// 全部密钥、签名与报告均为测试内自造临时数据，不联网、不读真实密钥。
@main
struct SignedInventoryTests {
    static func main() {
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = key.publicKey.rawRepresentation
        let fingerprint = SHA256.hash(data: publicKey).map { String(format: "%02x", $0) }.joined()
        let deviceID = String(fingerprint.prefix(32))
        var passed = 0
        var failed = 0

        func check(_ label: String, _ condition: @autoclosure () -> Bool) {
            if condition() { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
        }

        func sameError(_ thrown: Error, _ expected: Error) -> Bool {
            if let thrown = thrown as? SignedInventoryError, let expected = expected as? SignedInventoryError {
                return thrown == expected
            }
            if let thrown = thrown as? SnapshotError, let expected = expected as? SnapshotError {
                return thrown == expected
            }
            return false
        }

        /// 四字段原始报告字节（自造样本）。
        func payload(device: String = deviceID, platform: String = "darwin",
                     architecture: String = "arm64", reported: Int64) -> Data {
            Data(#"{"device_id":"\#(device)","platform":"\#(platform)","architecture":"\#(architecture)","reported_ms":\#(reported)}"#.utf8)
        }

        func signedContent(_ payload: Data) -> Data {
            Data("nps-inventory-v1".utf8) + Data([0]) + payload
        }

        /// 组装外层四字段 JSON；默认用测试密钥对真实内容签名。
        func file(payload: Data, signature: Data? = nil, publicKey: Data = publicKey,
                  version: Any = 1) -> Data {
            let signature = signature ?? (try! key.signature(for: signedContent(payload)))
            let body: [String: Any] = [
                "version": version,
                "public_key": publicKey.base64EncodedString(),
                "payload": payload.base64EncodedString(),
                "signature": signature.base64EncodedString(),
            ]
            return try! JSONSerialization.data(withJSONObject: body)
        }

        // 有效资料：验签、指纹、字段与本地 observed_ms 全部成立。
        let good = file(payload: payload(reported: 1_700_000_000_000))
        do {
            let parsed = try SignedInventory.parse(good, now: now)
            check("有效资料解析并给出指纹", parsed.fingerprint == fingerprint
                  && parsed.fingerprint.count == 64
                  && parsed.fingerprint.allSatisfy { $0.isHexDigit && !$0.isUppercase })
            check("快照字段与 payload 一致", parsed.snapshot.deviceID == deviceID
                  && parsed.snapshot.platform == "darwin" && parsed.snapshot.architecture == "arm64"
                  && Int64((parsed.snapshot.reportedAt.timeIntervalSince1970 * 1000).rounded()) == 1_700_000_000_000)
            let observedMS = Int64((parsed.snapshot.observedAt.timeIntervalSince1970 * 1000).rounded())
            check("observed_ms 为本地解析时刻", observedMS == Int64(now.timeIntervalSince1970 * 1000)
                  && observedMS >= 1_700_000_000_000)
        } catch { check("有效资料解析", false) }

        // 同一资料换更晚的解析时刻仍有效，observed_ms 随之更新。
        do {
            let later = Date(timeIntervalSince1970: 1_900_000_500)
            let parsed = try SignedInventory.parse(good, now: later)
            check("换解析时刻 observed_ms 更新", Int64((parsed.snapshot.observedAt.timeIntervalSince1970 * 1000).rounded())
                  == 1_900_000_500_000)
        } catch { check("换解析时刻解析", false) }

        /// 断言一条被拒绝并给出指定错误。
        func reject(_ label: String, _ data: Data, _ expected: Error) {
            do {
                _ = try SignedInventory.parse(data, now: now)
                failed += 1
                print("FAIL: \(label)（应被拒绝）")
            } catch {
                if sameError(error, expected) { passed += 1 }
                else { failed += 1; print("FAIL: \(label) 错误不符：\(error)") }
            }
        }

        // 外层契约。
        reject("超过 64 KiB 拒绝", Data(repeating: 0x20, count: 65537),
               SignedInventoryError.tooLarge(bytes: 65537))
        reject("外层非 JSON 拒绝", Data("not json".utf8), SignedInventoryError.notJSON)
        reject("外层顶层数组拒绝", Data("[1,2]".utf8), SignedInventoryError.notObject)
        let body = try! JSONSerialization.jsonObject(with: good) as! [String: Any]
        var withoutSignature = body
        withoutSignature.removeValue(forKey: "signature")
        reject("外层缺少字段拒绝", try! JSONSerialization.data(withJSONObject: withoutSignature),
               SignedInventoryError.missingFields(["signature"]))
        var withExtra = body
        withExtra["extra"] = 1
        reject("外层未知字段拒绝", try! JSONSerialization.data(withJSONObject: withExtra),
               SignedInventoryError.unknownFields(["extra"]))
        reject("version 为 2 拒绝", file(payload: payload(reported: 1_700_000_000_000), version: 2),
               SignedInventoryError.versionNotOne)
        reject("version 为字符串拒绝", file(payload: payload(reported: 1_700_000_000_000), version: "1"),
               SignedInventoryError.versionNotOne)
        reject("version 为布尔拒绝", file(payload: payload(reported: 1_700_000_000_000), version: true),
               SignedInventoryError.versionNotOne)
        reject("version 为 1.5 拒绝", file(payload: payload(reported: 1_700_000_000_000), version: 1.5),
               SignedInventoryError.versionNotOne)

        // Base64 与长度。
        var badKey = body
        badKey["public_key"] = "!!not-base64!!"
        reject("public_key 非 Base64 拒绝", try! JSONSerialization.data(withJSONObject: badKey),
               SignedInventoryError.malformedBase64(field: "public_key"))
        var unpadded = body
        unpadded["public_key"] = String((body["public_key"] as! String).dropLast())
        reject("去掉填充的 Base64 拒绝", try! JSONSerialization.data(withJSONObject: unpadded),
               SignedInventoryError.malformedBase64(field: "public_key"))
        var sigNumber = body
        sigNumber["signature"] = 5
        reject("signature 非文本拒绝", try! JSONSerialization.data(withJSONObject: sigNumber),
               SignedInventoryError.malformedBase64(field: "signature"))
        reject("public_key 31 字节拒绝", file(payload: payload(reported: 1_700_000_000_000),
                                                publicKey: publicKey.dropLast()),
               SignedInventoryError.publicKeyLength(31))
        reject("public_key 33 字节拒绝", file(payload: payload(reported: 1_700_000_000_000),
                                                publicKey: publicKey + Data([0])),
               SignedInventoryError.publicKeyLength(33))
        reject("signature 63 字节拒绝", file(payload: payload(reported: 1_700_000_000_000),
                                               signature: try! key.signature(for: signedContent(payload(reported: 1_700_000_000_000))).dropFirst()),
               SignedInventoryError.signatureLength(63))

        // 验签与内容。
        let original = payload(reported: 1_700_000_000_000)
        let tampered = payload(reported: 1_700_000_500_000)
        reject("篡改 payload 拒绝", file(payload: tampered,
                                          signature: try! key.signature(for: signedContent(original))),
               SignedInventoryError.signatureMismatch)
        let otherKey = Curve25519.Signing.PrivateKey()
        reject("换密钥签名拒绝", file(payload: original,
                                       signature: try! otherKey.signature(for: signedContent(original))),
               SignedInventoryError.signatureMismatch)

        // payload 契约。
        reject("payload 非 JSON 拒绝", file(payload: Data("not json".utf8)),
               SignedInventoryError.payloadNotJSON)
        reject("payload 顶层数组拒绝", file(payload: Data("[1,2]".utf8)),
               SignedInventoryError.payloadNotObject)
        reject("payload 缺少字段拒绝", file(payload: Data(#"{"device_id":"\#(deviceID)","platform":"darwin"}"#.utf8)),
               SignedInventoryError.missingFields(["architecture", "reported_ms"]))
        reject("payload 未知字段拒绝",
               file(payload: Data(#"{"device_id":"\#(deviceID)","platform":"darwin","architecture":"arm64","reported_ms":1700000000000,"online":true}"#.utf8)),
               SignedInventoryError.unknownFields(["online"]))
        reject("device_id 与指纹不符拒绝", file(payload: payload(device: String(repeating: "ab", count: 16),
                                                                  reported: 1_700_000_000_000)),
               SignedInventoryError.deviceIDMismatch)

        // 复用 StatusSnapshot.parse 的字段与时间校验。
        reject("payload 平台非法拒绝", file(payload: payload(platform: "Darwin", reported: 1_700_000_000_000)),
               SnapshotError.platformValue("Darwin"))
        reject("payload 上报非正拒绝", file(payload: payload(reported: 0)),
               SnapshotError.reportedNotPositive)
        reject("payload 上报未来拒绝", file(payload: payload(reported: 1_900_000_001_000)),
               SnapshotError.observedBeforeReported)

        if failed > 0 { exit(1) }
        print("PASS: signed inventory parse, verify and rejects (\(passed) checks)")
    }
}
