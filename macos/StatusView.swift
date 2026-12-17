import AppKit
import UniformTypeIdentifiers
import Darwin

/// Displays one user-selected report in memory, never a live connection.
@MainActor
final class StatusView: NSObject, NSWindowDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 610, height: 384),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
    private let values = (0..<5).map { _ in NSTextField(labelWithString: "—") }
    private let comparison = NSTextField(wrappingLabelWithString: "—")
    private let message = NSTextField(wrappingLabelWithString: "")
    private let compareButton = NSButton()
    private let clearButton = NSButton()
    /// 当前显示的第一份报告；第二份仅在对比时解析，不保存、不持久化。
    private var current: StatusSnapshot?

    override init() {
        super.init()
        window.title = "设备状态报告"
        window.delegate = self
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.center()

        let title = NSTextField(labelWithString: "最近导入的报告")
        title.font = .systemFont(ofSize: 21, weight: .semibold)
        let note = NSTextField(labelWithString: "只读快照 · 当前在线状态未知。报告由本机文件提供，未核验来源。")
        note.textColor = .secondaryLabelColor
        let labels = ["设备 ID", "操作系统", "处理器架构", "上报时间 (UTC)", "接收时间 (UTC)"]
        let grid = NSGridView()
        grid.rowSpacing = 10
        grid.columnSpacing = 20
        for (key, field) in zip(labels, values) {
            let label = NSTextField(labelWithString: key)
            label.textColor = .secondaryLabelColor
            field.setAccessibilityLabel(key)
            field.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
            field.isSelectable = true
            field.lineBreakMode = .byTruncatingMiddle
            field.widthAnchor.constraint(equalToConstant: 415).isActive = true
            grid.addRow(with: [label, field])
        }
        let comparisonLabel = NSTextField(labelWithString: "对比结果")
        comparisonLabel.textColor = .secondaryLabelColor
        comparison.setAccessibilityLabel("对比结果")
        comparison.font = .systemFont(ofSize: 13)
        comparison.isSelectable = true
        comparison.widthAnchor.constraint(equalToConstant: 415).isActive = true
        grid.addRow(with: [comparisonLabel, comparison])
        let open = NSButton(title: "打开本地报告…", target: self, action: #selector(choose))
        open.keyEquivalent = "\r"
        compareButton.title = "对比另一份报告…"
        compareButton.bezelStyle = .rounded
        compareButton.target = self
        compareButton.action = #selector(compare)
        clearButton.title = "清除显示"
        clearButton.bezelStyle = .rounded
        clearButton.target = self
        clearButton.action = #selector(clear)
        let actions = NSStackView(views: [open, compareButton, clearButton])
        let root = NSStackView(views: [title, note, grid, actions, message])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.translatesAutoresizingMaskIntoConstraints = false
        let content = window.contentView!
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            root.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -16),
            message.widthAnchor.constraint(equalTo: root.widthAnchor)
        ])
        clear()
    }

    func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { clear() }

    @objc private func clear() {
        current = nil
        for field in values { field.stringValue = "—" }
        comparison.stringValue = "—"
        compareButton.isEnabled = false
        clearButton.isEnabled = false
        message.textColor = .secondaryLabelColor
        message.stringValue = "请选择本地 JSON 文件。关闭窗口后清除显示，不会更改文件。"
    }

    /// UTC 毫秒精度格式化：两份仅相差 1 毫秒的报告在界面上也能区分。
    private static func utcFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }

    private func display(_ report: StatusSnapshot) {
        let utc = Self.utcFormatter()
        let strings = [report.deviceID, report.platform, report.architecture,
                       utc.string(from: report.reportedAt), utc.string(from: report.observedAt)]
        for (field, text) in zip(values, strings) { field.stringValue = text }
        current = report
        compareButton.isEnabled = true
        clearButton.isEnabled = true
        message.textColor = .secondaryLabelColor
        message.stringValue = "已读取一份报告，仅为导入时刻的只读快照，不代表设备当前在线。若要查看更新，请重新打开文件。"
    }

    /// 用户手动选择第二份本地 JSON 与当前报告对比。读取、大小与校验完全沿用
    /// 首次导入的规则；解析前先丢弃旧对比结果，失败只报告本次失败，不残留旧结论。
    @objc private func compare() {
        guard let _ = current else { return }
        let panel = NSOpenPanel()
        panel.title = "选择另一份本地设备状态报告"
        panel.allowedContentTypes = [.json]
        panel.resolvesAliases = false
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        discardComparison()
        do {
            let second = try StatusSnapshot.parse(try Self.read(url), now: Date())
            apply(second)
        } catch {
            failCompare(error)
        }
    }

    /// 显示第二份报告与当前报告的对比结论；不改动首次导入的显示内容。
    private func apply(_ second: StatusSnapshot) {
        guard let first = current else { return }
        let result = StatusSnapshot.compare(first: first, second: second)
        comparison.stringValue = Self.summary(result, first: first, second: second)
        message.textColor = .secondaryLabelColor
        if result.verdict == .differentDevice {
            message.stringValue = "已读取第二份报告，但设备 ID 与当前报告不同，无法对比。两份文件都不代表设备当前在线。"
        } else {
            message.stringValue = "已对比两份本地报告，结论只描述文件内容先后，不代表设备当前在线。"
        }
    }

    /// 对比失败：清空对比显示并说明原因，旧结果不得误报为本次结果。
    private func failCompare(_ error: Error) {
        discardComparison()
        message.textColor = .systemRed
        message.stringValue = "对比失败：\(Self.describe(error))"
    }

    private func discardComparison() { comparison.stringValue = "—" }

    /// 把对比结论渲染为一行中文说明，仅陈述两份文件的事实差异，不推断在线状态。
    private static func summary(_ result: SnapshotComparison,
                                first: StatusSnapshot, second: StatusSnapshot) -> String {
        let verdict: String
        switch result.verdict {
        case .differentDevice: return "无法对比：两份报告的设备 ID 不同。"
        case .identical: verdict = "两份报告内容完全一致。"
        case .secondNewer: verdict = "第二份报告较新。"
        case .secondOlder: verdict = "第二份报告较旧。"
        case .conflicting: verdict = "两份报告上报时间相同但内容冲突。"
        }
        var parts = [verdict]
        if result.platformChanged { parts.append("平台变化：\(first.platform) → \(second.platform)。") }
        if result.architectureChanged { parts.append("架构变化：\(first.architecture) → \(second.architecture)。") }
        return parts.joined(separator: " ")
    }

    @objc private func choose() {
        let panel = NSOpenPanel()
        panel.title = "打开本地设备状态报告"
        panel.allowedContentTypes = [.json]
        panel.resolvesAliases = false
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        clear()
        do {
            let bytes = try Self.read(url)
            display(try StatusSnapshot.parse(bytes, now: Date()))
        } catch {
            message.textColor = .systemRed
            message.stringValue = "导入失败：\(Self.describe(error))"
        }
    }

    /// 将读取与解析错误转换为精确中文提示；解析错误自带分类说明。
    private static func describe(_ error: Error) -> String {
        if let snapshotError = error as? SnapshotError {
            return snapshotError.localizedDescription
        }
        if let cocoaError = error as? CocoaError {
            switch cocoaError.code {
            case .fileReadUnsupportedScheme: return "仅支持本地文件路径。"
            case .fileReadNoPermission: return "文件不在本地卷或已交给云同步，已拒绝读取。"
            case .fileReadCorruptFile: return "文件不是常规文件或内容读取不完整。"
            case .fileReadUnknown: return "无法打开所选文件。"
            default: break
            }
        }
        return "未知错误：\(error.localizedDescription)"
    }

    static func read(_ url: URL) throws -> Data {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let attrs = try url.resourceValues(forKeys: [.volumeIsLocalKey, .isUbiquitousItemKey])
        guard attrs.volumeIsLocal == true, attrs.isUbiquitousItem != true else {
            throw CocoaError(.fileReadNoPermission)
        }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0 else { throw CocoaError(.fileReadCorruptFile) }
        guard info.st_size <= StatusSnapshot.maxBytes else {
            throw SnapshotError.tooLarge(bytes: Int(info.st_size))
        }
        guard let bytes = try handle.read(upToCount: StatusSnapshot.maxBytes + 1),
              bytes.count == Int(info.st_size) else { throw CocoaError(.fileReadCorruptFile) }
        return bytes
    }

    static func checkUI() -> Bool {
        if CommandLine.arguments.contains("--check-local-report") {
            let file = URL(fileURLWithPath: "build/status-report.json")
            do {
                let real = try StatusSnapshot.parse(read(file), now: Date())
                let actual = StatusView()
                actual.display(real)
                actual.window.contentView?.layoutSubtreeIfNeeded()
                guard actual.values[0].stringValue == real.deviceID,
                      actual.values[1].stringValue == real.platform,
                      actual.values[2].stringValue == real.architecture,
                      actual.clearButton.isEnabled else { return false }
                actual.apply(real)
                actual.window.contentView?.layoutSubtreeIfNeeded()
                guard actual.comparison.stringValue == "两份报告内容完全一致。" else { return false }
                print("PASS: compare imported report with itself in AppKit")
                print("PASS: imported local Worker report in AppKit")
            } catch { print("FAIL: local report import"); return false }
        }
        if CommandLine.arguments.contains("--check-batch-pair") {
            do {
                // 与手动操作完全相同的本地读取、解析、显示与比较路径。
                let before = try StatusSnapshot.parse(read(URL(fileURLWithPath: "build/batch-before.json")), now: Date())
                let after = try StatusSnapshot.parse(read(URL(fileURLWithPath: "build/batch-after.json")), now: Date())
                let utc = utcFormatter()
                let pair = StatusView()
                pair.display(before)
                pair.window.contentView?.layoutSubtreeIfNeeded()
                guard pair.values[0].stringValue == before.deviceID,
                      pair.values[3].stringValue == utc.string(from: before.reportedAt),
                      pair.values[4].stringValue == utc.string(from: before.observedAt),
                      utc.string(from: before.reportedAt) != utc.string(from: after.reportedAt),
                      pair.clearButton.isEnabled, pair.compareButton.isEnabled else {
                    print("FAIL: batch pair first report display with milliseconds"); return false
                }
                pair.apply(after)
                pair.window.contentView?.layoutSubtreeIfNeeded()
                guard pair.comparison.stringValue == "第二份报告较新。",
                      pair.values[0].stringValue == before.deviceID,
                      pair.values[1].stringValue == before.platform,
                      pair.values[2].stringValue == before.architecture,
                      pair.values[3].stringValue == utc.string(from: before.reportedAt) else {
                    print("FAIL: batch pair newer verdict without overwriting first report"); return false
                }
                pair.clear()
                pair.window.contentView?.layoutSubtreeIfNeeded()
                guard !pair.clearButton.isEnabled, !pair.compareButton.isEnabled,
                      pair.values.allSatisfy({ $0.stringValue == "—" }),
                      pair.comparison.stringValue == "—" else {
                    print("FAIL: batch pair clear"); return false
                }
                print("PASS: batch pair before/after in AppKit")
            } catch { print("FAIL: batch pair import"); return false }
        }
        let view = StatusView()
        let sample = StatusSnapshot(deviceID: "0123456789abcdef0123456789abcdef",
                                    platform: "darwin", architecture: "arm64",
                                    reportedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                    observedAt: Date(timeIntervalSince1970: 1_800_000_001))
        view.display(sample)
        view.window.contentView?.layoutSubtreeIfNeeded()
        guard view.values.map({ $0.stringValue }) == [
            sample.deviceID, "darwin", "arm64", "2027-01-15T08:00:00.000Z", "2027-01-15T08:00:01.000Z"
        ], view.clearButton.isEnabled else { return false }
        guard view.compareButton.isEnabled else { return false }
        // 对比显示：与自身对比应判内容一致。
        view.apply(sample)
        view.window.contentView?.layoutSubtreeIfNeeded()
        guard view.comparison.stringValue == "两份报告内容完全一致。" else { return false }
        // 同时间但平台不同：同时间内容冲突并标出平台变化。
        let conflicting = StatusSnapshot(deviceID: "0123456789abcdef0123456789abcdef",
                                         platform: "linux", architecture: "arm64",
                                         reportedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                         observedAt: Date(timeIntervalSince1970: 1_800_000_000))
        view.apply(conflicting)
        view.window.contentView?.layoutSubtreeIfNeeded()
        guard view.comparison.stringValue == "两份报告上报时间相同但内容冲突。 平台变化：darwin → linux。" else { return false }
        // 对比失败：旧结论必须清空，不得误报为本次结果。
        view.failCompare(SnapshotError.notJSON)
        view.window.contentView?.layoutSubtreeIfNeeded()
        guard view.comparison.stringValue == "—",
              view.message.stringValue.hasPrefix("对比失败：") else { return false }
        // 第二份较新且平台、架构变化；首次导入的显示不得被覆盖。
        let newer = StatusSnapshot(deviceID: "0123456789abcdef0123456789abcdef",
                                   platform: "linux", architecture: "amd64",
                                   reportedAt: Date(timeIntervalSince1970: 1_800_000_100),
                                   observedAt: Date(timeIntervalSince1970: 1_800_000_100))
        view.apply(newer)
        view.window.contentView?.layoutSubtreeIfNeeded()
        guard view.comparison.stringValue == "第二份报告较新。 平台变化：darwin → linux。 架构变化：arm64 → amd64。",
              view.values[1].stringValue == "darwin", view.values[2].stringValue == "arm64" else { return false }
        // 清除检查：两份数据一并清空。
        view.clear()
        return !view.clearButton.isEnabled && !view.compareButton.isEnabled
            && view.values.allSatisfy { $0.stringValue == "—" } && view.comparison.stringValue == "—"
    }
}
