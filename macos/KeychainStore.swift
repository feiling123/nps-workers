import Foundation
import Security

/// R12K：设备密钥钥匙串存取（自 R12J 的 AdminWindow 抽出为独立文件保留；
/// 原独立实现参考了 NotesStore 的 SecItem 模式，本机离线笔记已删除）。
protocol DeviceKeyStoring: AnyObject {
    @discardableResult func save(key: String, record: String) -> Bool
    func load(record: String) -> String?
    @discardableResult func delete(record: String) -> Bool
}

/// 钥匙串实现：服务 "nps-workers.device-key"，账户 = record_id；rotate 覆盖旧条目。
/// 风险边界：条目保存在登录钥匙串，同一登录会话内的本机进程可读取。
final class KeychainDeviceKeyStore: DeviceKeyStoring {
    private let service: String

    init(service: String = "nps-workers.device-key") {
        self.service = service
    }

    func save(key: String, record: String) -> Bool {
        let data = Data(key.utf8)
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: record,
            kSecAttrSynchronizable as String: false
        ]
        let status = SecItemCopyMatching(identity as CFDictionary, nil)
        if status == errSecSuccess {
            let update = [kSecValueData as String: data]
            return SecItemUpdate(identity as CFDictionary, update as CFDictionary) == errSecSuccess
        }
        guard status == errSecItemNotFound else { return false }
        var item = identity
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func load(record: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: record,
            kSecAttrSynchronizable as String: false,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var existing: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &existing) == errSecSuccess,
              let data = existing as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    @discardableResult func delete(record: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: record,
            kSecAttrSynchronizable as String: false
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// 内存版密钥存取（演示/自检路径使用，不触真实钥匙串）。
final class MemoryDeviceKeyStore: DeviceKeyStoring {
    private let lock = NSLock()
    private var map: [String: String] = [:]

    func save(key: String, record: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        map[record] = key
        return true
    }

    func load(record: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return map[record]
    }

    @discardableResult func delete(record: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        map[record] = nil
        return true
    }
}
