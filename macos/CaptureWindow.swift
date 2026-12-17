import AppKit

/// Short, foreground-only collection. The pipe carries snapshots, never commands.
@MainActor
final class CaptureWindow {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 295),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
    private let state = NSTextField(labelWithString: "等待本机第一份报告…")
    private let detail = NSTextField(labelWithString: "尚未登记")
    private let progress = NSProgressIndicator()
    private var capture = LocalCapture()

    func start(testing: Bool) {
        window.title = "NPS · 本机前台采集"
        window.isReleasedWhenClosed = false
        state.font = .systemFont(ofSize: 20, weight: .semibold)
        detail.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        detail.maximumNumberOfLines = 5
        detail.isSelectable = true
        progress.isIndeterminate = false
        progress.maxValue = 4
        let note = NSTextField(labelWithString: "仅本次本机进程有效。登记信息保存在临时数据库中。")
        note.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [state, progress, detail, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        let root = window.contentView!
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 28),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -28),
            progress.widthAnchor.constraint(equalTo: stack.widthAnchor),
            detail.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        if !testing {
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        Task { await consume(testing: testing) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, !self.finished else { return }
            self.finish(success: false, testing: testing)
        }
    }

    private var finished = false

    private func consume(testing: Bool) async {
        let utc = ISO8601DateFormatter()
        utc.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var line = Data()
        do {
            for try await byte in FileHandle.standardInput.bytes {
                if finished { return }
                if byte != 10 {
                    guard line.count < StatusSnapshot.maxBytes else { throw CocoaError(.fileReadCorruptFile) }
                    line.append(byte)
                    continue
                }
                guard capture.count < 4 else { throw CocoaError(.fileReadCorruptFile) }
                try capture.accept(line, now: Date())
                line.removeAll(keepingCapacity: true)
                guard let value = capture.latest else { throw CocoaError(.fileReadCorruptFile) }
                state.stringValue = "已临时登记 · 本机采集中  \(capture.count) / 4"
                progress.doubleValue = Double(capture.count)
                detail.stringValue = """
                记录 ID    \(value.deviceID)
                本机系统   \(value.platform) / \(value.architecture)
                采集时间   \(utc.string(from: value.reportedAt))
                接收时间   \(utc.string(from: value.observedAt))
                """
                window.contentView?.layoutSubtreeIfNeeded()
                if testing { print("AppKit sample \(capture.count)"); fflush(stdout) }
            }
            finish(success: line.isEmpty && capture.count == 4 && progress.doubleValue == 4, testing: testing)
        } catch {
            finish(success: false, testing: testing)
        }
    }

    private func finish(success: Bool, testing: Bool) {
        guard !finished else { return }
        finished = true
        state.stringValue = success ? "本机采集已结束 · 4 / 4" : "采集中断 · 本次数据不完整"
        if !success {
            detail.stringValue = "请重新启动本机采集。"
            progress.doubleValue = 0
            capture = LocalCapture()
        }
        if testing {
            print(success ? "PASS: AppKit local capture" : "FAIL: AppKit local capture")
            exit(success ? 0 : 1)
        }
    }
}
