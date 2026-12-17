import Foundation

extension LocalRecord {
    static func adding(_ report: SignedInventory, to current: [LocalRecord],
                       confirmed: String?) throws -> (rows: [LocalRecord], selected: LocalRecord) {
        var rows = current
        let sample = report.snapshot
        let index = rows.firstIndex { $0.asset?.identifier == sample.deviceID }
        var row: LocalRecord
        if let index {
            row = rows[index]
        } else {
            guard confirmed?.lowercased() == report.fingerprint else { throw AssetIssue.mismatch }
            row = LocalRecord(id: UUID(), name: "\(sample.platform) · \(sample.deviceID.prefix(8))",
                              group: "", note: "", asset: Asset(fingerprint: report.fingerprint))
        }
        guard var asset = row.asset, asset.fingerprint == report.fingerprint else { throw AssetIssue.mismatch }
        guard asset.state == .enabled else { throw AssetIssue.blocked }
        if let last = asset.samples.last, sample.reportedAt <= last.reported { throw AssetIssue.stale }
        asset.samples.append(.init(platform: sample.platform, architecture: sample.architecture,
                                   reported: sample.reportedAt, imported: sample.observedAt))
        asset.samples = Array(asset.samples.suffix(32))
        asset.log(index == nil ? "首次核对指纹并登记" : "导入已验证报告")
        row.asset = asset
        if let index { rows[index] = row } else { rows.append(row) }
        return (rows,row)
    }
}
