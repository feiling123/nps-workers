import Foundation

struct Asset: Codable, Equatable {
    struct Sample: Codable, Equatable {
        let platform, architecture: String
        let reported, imported: Date
    }
    enum State: String, Codable { case enabled = "接收中", paused = "暂停导入", revoked = "已撤销" }
    let fingerprint: String
    var samples: [Sample] = []
    var state = State.enabled
    var revision = 0
    var reviewHours = 0
    var events: [String] = []
    var identifier: String { String(fingerprint.prefix(32)) }
    var valid: Bool {
        fingerprint.utf8.count == 64 && fingerprint.allSatisfy { "0123456789abcdef".contains($0) }
        && (1...32).contains(samples.count) && revision > 0 && events.count <= 32
        && (0...8760).contains(reviewHours)
        && zip(samples,samples.dropFirst()).allSatisfy { $0.reported < $1.reported }
    }
    mutating func log(_ text: String) {
        revision += 1
        events = Array((events + ["v\(revision)  \(Date().ISO8601Format())  \(text)"]).suffix(32))
    }
    mutating func configure(_ next: State, hours: Int) throws {
        guard state != .revoked, (0...8760).contains(hours) else { throw AssetIssue.blocked }
        if state == next && reviewHours == hours { return }
        state = next
        reviewHours = hours
        log("\(next.rawValue) · 复查间隔 \(hours) 小时")
    }
    func nextReview(now: Date) -> String {
        guard state == .enabled, reviewHours > 0, let last = samples.last else { return "无复查计划" }
        let date = last.reported.addingTimeInterval(Double(reviewHours)*3600)
        return (date <= now ? "已到期 " : "下次复查 ") + date.formatted(date: .abbreviated, time: .shortened)
    }
}

enum AssetIssue: Error, LocalizedError {
    case mismatch, stale, blocked
    var errorDescription: String? {
        switch self {
        case .mismatch: return "指纹未匹配，请在设备上独立核对。"
        case .stale: return "已有相同或更新的报告，本次未写入。"
        case .blocked: return "该记录已暂停或撤销，不能导入。"
        }
    }
}
