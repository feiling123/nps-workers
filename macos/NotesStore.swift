import Foundation
import CryptoKit
import Security
import Darwin

struct LocalRecord: Codable, Equatable {
    var id: UUID
    var name: String
    var group: String
    var note: String
    var asset: Asset? = nil
}

enum NotesError: LocalizedError {
    case invalid, keyUnavailable, missingKey, changed, locked, tooLarge, unsuitable
    var errorDescription: String? {
        switch self {
        case .invalid: return "资料无效、已损坏，或与本机密钥不匹配。"
        case .keyUnavailable: return "无法访问本应用的钥匙串项目。请检查本机钥匙串状态。"
        case .missingKey: return "找不到本机资料密钥。无法用新密钥读取原有资料。"
        case .changed: return "本地资料已经变更，请重新打开资料窗口后再编辑。"
        case .locked: return "资料正由其他窗口使用，请稍后重试。"
        case .tooLarge: return "资料过大。最多 1,000 条，名称和分组各 256 字节，备注 4,096 字节。"
        case .unsuitable: return "请输入设备名称，并确保记录标识不重复。"
        }
    }
}

// One application-owned key. A missing key is never regenerated on a read.
private enum LocalKey {
    static func get(create: Bool) throws -> SymmetricKey {
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "local.npsworkers.management.preview.notes.v1",
            kSecAttrAccount as String: "local-inventory",
            kSecAttrSynchronizable as String: false
        ]
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var existing: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &existing)
        if status == errSecSuccess, let data = existing as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        guard status == errSecItemNotFound else { throw NotesError.keyUnavailable }
        guard create else { throw NotesError.missingKey }
        let fresh = SymmetricKey(size: .bits256)
        var item = identity
        item[kSecValueData as String] = fresh.withUnsafeBytes { Data($0) }
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let result = SecItemAdd(item as CFDictionary, nil)
        if result == errSecDuplicateItem { return try get(create: false) }
        guard result == errSecSuccess else { throw NotesError.keyUnavailable }
        return fresh
    }
}

@MainActor
final class NotesStore {
    private static let header = Data("NPSNOTES:1\n".utf8)
    private static let maxSize = 8 * 1024 * 1024
    private let file: URL
    private let key: (Bool) throws -> SymmetricKey
    private var loaded = false
    private var revision: SHA256.Digest?

    convenience init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.init(file: base.appendingPathComponent("NPS Management/Inventory.npsnotes"), key: LocalKey.get)
    }

    init(file: URL, key: @escaping (Bool) throws -> SymmetricKey) {
        self.file = file
        self.key = key
    }

    private func validate(_ rows: [LocalRecord]) throws {
        guard rows.count <= 1000, rows.allSatisfy({
            $0.name.utf8.count <= 256 && $0.group.utf8.count <= 256 && $0.note.utf8.count <= 4096
        }) else { throw NotesError.tooLarge }
        let assets = rows.compactMap(\.asset)
        guard assets.allSatisfy(\.valid), Set(assets.map(\.identifier)).count == assets.count else { throw NotesError.invalid }
        guard Set(rows.map(\.id)).count == rows.count,
              rows.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        else { throw NotesError.unsuitable }
    }

    func readRecovery(_ url: URL) throws -> Data {
        let attrs = try url.resourceValues(forKeys: [.volumeIsLocalKey,.isUbiquitousItemKey])
        guard url.isFileURL, attrs.volumeIsLocal == true, attrs.isUbiquitousItem != true else { throw NotesError.invalid }
        return try read(url)
    }

    private func read(_ url: URL) throws -> Data {
        // Atomic replacement changes the inode. Inspect the opened file instead
        // of cached URL resource values, which may describe the previous revision.
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { throw CocoaError(.fileReadNoSuchFile) }
            throw NotesError.invalid
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw NotesError.invalid }
        guard info.st_size <= Self.maxSize else { throw NotesError.tooLarge }
        let length = Int(info.st_size)
        let data = try handle.read(upToCount: Self.maxSize + 1) ?? Data()
        guard data.count == length else { throw NotesError.invalid }
        return data
    }

    private func current() throws -> Data? {
        do { return try read(file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private func decode(_ data: Data) throws -> [LocalRecord] {
        guard data.starts(with: Self.header) else { throw NotesError.invalid }
        let secret = try key(false)
        do {
            let box = try AES.GCM.SealedBox(combined: Data(data.dropFirst(Self.header.count)))
            let plain = try AES.GCM.open(box, using: secret, authenticating: Self.header)
            let rows = try JSONDecoder().decode([LocalRecord].self, from: plain)
            try validate(rows)
            return rows
        } catch { throw NotesError.invalid }
    }

    func load() throws -> [LocalRecord] {
        let data = try current()
        let rows = try data.map(decode) ?? []
        loaded = true
        revision = data.map { SHA256.hash(data: $0) }
        return rows
    }

    private func locked<T>(_ body: () throws -> T) throws -> T {
        let dir = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = open(dir.appendingPathComponent(".inventory.lock").path, O_RDWR | O_CREAT | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw NotesError.locked }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw NotesError.locked }
        return try body()
    }

    func replace(_ records: [LocalRecord]) throws {
        try validate(records)
        try locked { try write(records) }
    }

    // Called only after a separate recovery confirmation. A good or changed file
    // must never be silently replaced by the damaged-file recovery path.
    func recoverDamaged(from archive: Data, expected: SHA256.Digest) throws -> URL {
        try locked {
            guard let prior = try current(), SHA256.hash(data: prior) == expected else {
                throw NotesError.changed
            }
            do {
                _ = try decode(prior)
                throw NotesError.changed
            } catch NotesError.invalid {}
            _ = try decode(archive)
            let preserved = file.deletingLastPathComponent()
                .appendingPathComponent("Damaged-" + UUID().uuidString + ".original")
            try prior.write(to: preserved, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: preserved.path)
            guard try read(preserved) == prior else { throw NotesError.invalid }
            try install(archive)
            loaded = true
            return preserved
        }
    }

    func damagedRevision() throws -> SHA256.Digest? {
        guard let data = try current() else { return nil }
        do { _ = try decode(data); return nil }
        catch NotesError.invalid { return SHA256.hash(data: data) }
    }

    func verifiedArchive(_ url: URL) throws -> (bytes: Data, rows: [LocalRecord]) {
        let bytes = try read(url)
        return (bytes, try decode(bytes))
    }

    private func write(_ records: [LocalRecord]) throws {
        let prior = try current()
        guard loaded, revision == prior.map({ SHA256.hash(data: $0) }) else { throw NotesError.changed }
        let plain = try JSONEncoder().encode(records)
        guard plain.count + Self.header.count + 28 <= Self.maxSize else { throw NotesError.tooLarge }
        let secret = try key(prior == nil)
        if let prior { _ = try decode(prior) }
        let sealed = try AES.GCM.seal(plain, using: secret, authenticating: Self.header)
        guard let bytes = sealed.combined else { throw NotesError.invalid }
        try install(Self.header + bytes)
    }

    private func install(_ output: Data) throws {
        let dir = file.deletingLastPathComponent()
        let tmp = dir.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try output.write(to: tmp, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600],ofItemAtPath: tmp.path)
        guard rename(tmp.path,file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        revision = SHA256.hash(data: output)
    }

    func exportCopy(to url: URL) throws {
        guard let data = try current() else { throw NotesError.invalid }
        _ = try decode(data)
        try data.write(to: url, options: .withoutOverwriting)
    }

    func inspectCopy(at url: URL) throws -> [LocalRecord] { try decode(read(url)) }
}
