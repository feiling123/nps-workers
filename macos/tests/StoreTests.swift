import Foundation
import CryptoKit

@main
@MainActor
struct StoreTests {
    static func rejected(_ attempt: () throws -> Void) {
        do { try attempt(); fatalError("expected rejection") } catch {}
    }
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("test.npsnotes")
        let copy = dir.appendingPathComponent("backup.npsnotes")
        let key = SymmetricKey(size: .bits256)
        let store = NotesStore(file:file) { _ in key }
        let initial = try store.load()
        precondition(initial.isEmpty)
        var record = LocalRecord(id: UUID(), name:"private-device-592",group:"private-group-792",note:"private-note-821")
        try store.replace([record])
        let saved = try Data(contentsOf:file)
        for field in [record.name, record.group, record.note] {
            precondition(saved.range(of:Data(field.utf8)) == nil)
        }
        let second = NotesStore(file:file) { _ in key }
        let restored = try second.load()
        precondition(restored == [record])
        try store.exportCopy(to:copy)
        rejected { try store.exportCopy(to:copy) }
        record.name = "改名"
        try store.replace([record])
        rejected { try second.replace([]) }
        rejected { try store.replace([record,record]) }
        let readBack = try store.load()
        precondition(readBack.first?.id == restored.first?.id && readBack == [record])
        let other = NotesStore(file:file) { _ in SymmetricKey(size:.bits256) }
        rejected { _ = try other.load() }
        let missing = NotesStore(file:file) { create in precondition(!create); throw NotesError.missingKey }
        rejected { _ = try missing.load() }
        var tampered = saved
        tampered[tampered.count-1] ^= 1
        let corrupt = dir.appendingPathComponent("bad.npsnotes")
        try tampered.write(to:corrupt)
        rejected { try store.replace(store.inspectCopy(at:corrupt)) }
        let intact = try store.load()
        precondition(intact == [record])
        try store.replace(store.inspectCopy(at:copy))
        let original = try second.load()
        precondition(original == restored)
        try second.replace([])
        let empty = try store.load()
        precondition(empty.isEmpty)
        try tampered.write(to: file)
        guard let damage = try store.damagedRevision() else { fatalError("damage missed") }
        rejected { _ = try store.recoverDamaged(from: tampered, expected: damage) }
        let unchanged = try Data(contentsOf: file)
        precondition(unchanged == tampered)
        let preserved = try store.recoverDamaged(from: saved, expected: damage)
        let raw = try Data(contentsOf: preserved)
        precondition(raw == tampered)
        let recovered = try store.load()
        precondition(recovered == restored)
        rejected { _ = try store.recoverDamaged(from: saved, expected: damage) }
        try Data().write(to:file)
        guard let truncated = try store.damagedRevision() else { fatalError("truncation missed") }
        _ = try store.recoverDamaged(from:saved,expected:truncated)
        let finalRecords = try store.load()
        precondition(finalRecords == restored)
        print("PASS: corrupt and empty file recovery, retained original, failed recovery and stale confirmation")
        print("PASS: encrypted local notes, rename, stale edit, duplicate ID, backup, tamper, wrong/missing key, restore, removal")
    }
}
