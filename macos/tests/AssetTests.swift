import Foundation
import CryptoKit

@main
struct AssetTests {
    enum Failure: Error { case unexpected }
    static func reject(_ block: () throws -> Void) throws {
        do { try block() } catch { return }
        throw Failure.unexpected
    }
    @MainActor static func main() throws {
        let args = CommandLine.arguments
        let root = URL(fileURLWithPath: args[1])
        let mark = args[2]
        let key = SymmetricKey(size: .bits256)
        let file = root.appendingPathComponent("records")
        let store = NotesStore(file: file) { _ in key }
        let empty = try store.load()
        let first = try SignedInventory.parse(Data(contentsOf: root.appendingPathComponent("first.json")), now: Date())
        let second = try SignedInventory.parse(Data(contentsOf: root.appendingPathComponent("second.json")), now: Date())
        try reject { _ = try LocalRecord.adding(first, to: empty, confirmed: nil) }
        try reject { _ = try LocalRecord.adding(first, to: empty, confirmed: "bad") }
        var start = try LocalRecord.adding(first, to: empty, confirmed: mark).selected
        start.name = "Test NAS"
        start.group = "North"
        start.note = "Test owner"
        try start.asset?.configure(.enabled, hours: 10)
        try store.replace([start])
        let data = try Data(contentsOf: file)
        for text in [mark, "Test owner", "Test NAS"] where data.range(of:Data(text.utf8)) != nil { throw Failure.unexpected }
        let old = try store.load()
        try reject { _ = try LocalRecord.adding(first, to: old, confirmed: nil) }
        let updated = try LocalRecord.adding(second, to: old, confirmed: nil)
        guard updated.rows.count == 1, updated.selected.id == start.id,
              updated.selected.name == start.name, updated.selected.group == start.group,
              updated.selected.note == start.note, updated.selected.asset?.samples.count == 2,
              updated.selected.asset?.reviewHours == 10 else { throw Failure.unexpected }
        try store.replace(updated.rows)
        let backup = root.appendingPathComponent("backup")
        try store.exportCopy(to: backup)
        guard try store.inspectCopy(at: backup) == updated.rows else { throw Failure.unexpected }
        try reject { _ = try LocalRecord.adding(first, to: updated.rows, confirmed: nil) }
        let pack = try Recovery.seal(updated.rows, now: Date())
        let recovered = try Recovery.open(pack.archive, code: pack.code, now: Date())
        let otherKey = SymmetricKey(size: .bits256)
        let target = root.appendingPathComponent("second-store")
        let newStore = NotesStore(file: target) { _ in otherKey }
        guard try newStore.load().isEmpty else { throw Failure.unexpected }
        try newStore.replace(recovered)
        guard try newStore.load() == updated.rows else { throw Failure.unexpected }
        try reject { _ = try store.inspectCopy(at: target) }
        print("PASS: transfer to empty inventory with independent encryption key")
        try start.asset?.configure(.paused, hours: 10)
        try reject { _ = try LocalRecord.adding(second, to: [start], confirmed: nil) }
        try start.asset?.configure(.enabled, hours: 10)
        try start.asset?.configure(.revoked, hours: 0)
        try reject { try start.asset?.configure(.enabled, hours: 0) }
        try reject { _ = try LocalRecord.adding(second, to: [start], confirmed: mark) }
        print("PASS: Go → Swift, pin, reimport, ordering, encrypted store, backup, pause and revoke")
    }
}
