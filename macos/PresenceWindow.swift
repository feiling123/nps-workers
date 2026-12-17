import AppKit

/// R12A 本地设备监测窗口。后台从 stdin 逐行读取 JSON 监测快照（每行至多
/// 64 KiB），复用 Presence.parse 严格解析与 PresenceFilter.rows 检索排序，
/// 在中文窗口展示在线数、最近上报、样本数以及可搜索、可筛选的设备列表，
/// 所有界面更新都发生在主线程。行超限、空值（null）或解析错误一律清空
/// 当前状态；EOF 或关闭窗口即退出进程。只读渲染：不联网、不持久化。
/// testing 模式使用隐藏窗口，每行仅在 stdout 打印一行
/// `PRESENCE total=N online=N` 或 `PRESENCE unavailable`，EOF 正常退出；
/// 供 Main.swift --presence 调用。
@MainActor
final class PresenceWindow: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    /// 单行 JSON 的字节上限（64 KiB），超限按无效处理并清空状态。
    static let maxLineBytes = 64 * 1024

    /// 自检与正常运行使用同一组控件。
    private lazy var window: NSWindow = {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 460),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "NPS · 本地设备监测"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.minSize = NSSize(width: 520, height: 360)
        window.delegate = self
        return window
    }()
    private lazy var summary = {
        let field = NSTextField(labelWithString: "暂无有效监测数据")
        field.font = .systemFont(ofSize: 15, weight: .semibold)
        return field
    }()
    private lazy var search = {
        let field = NSSearchField()
        field.placeholderString = "搜索设备 ID、平台或架构"
        field.sendsSearchStringImmediately = true
        field.target = self
        field.action = #selector(queryChanged)
        field.setContentHuggingPriority(NSLayoutConstraint.Priority(200), for: .horizontal)
        return field
    }()
    private lazy var filter = {
        let control = NSSegmentedControl(labels: ["全部", "在线", "离线"],
                                         trackingMode: .selectOne, target: self, action: #selector(modeChanged))
        control.selectedSegment = PresenceFilter.modeAll
        return control
    }()
    private lazy var table = {
        let table = NSTableView()
        table.dataSource = self
        table.delegate = self
        table.headerView = nil
        table.rowHeight = 32
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.usesAlternatingRowBackgroundColors = true
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("device"))
        column.isEditable = false
        column.width = 560
        table.addTableColumn(column)
        return table
    }()
    /// 汇总行与设备行共用的本地时间格式。
    private lazy var clock = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private var snapshot: Presence?
    private var rows: [Presence.Device] = []
    private var query = ""
    private var mode = PresenceFilter.modeAll
    private static let rowIdentifier = NSUserInterfaceItemIdentifier("presence.row")

    /// 启动监测，后台逐行读取 stdin。
    func start(testing: Bool) {
        assemble()
        if !testing {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        Task.detached(priority: .userInitiated) { [limit = Self.maxLineBytes] in
            await self.consume(testing: testing, limit: limit)
        }
    }

    /// 关闭窗口即退出进程。
    func windowWillClose(_ notification: Notification) { exit(0) }

    // MARK: stdin

    /// 后台逐行读取：超限的行丢弃至换行为止并按无效处理；换行即解析并交
    /// 主线程渲染；EOF（含末尾未换行的残余行）后正常退出，读取错误同样
    /// 按流结束处理。
    private nonisolated func consume(testing: Bool, limit: Int) async {
        var line = Data()
        var overflow = false
        do {
            for try await byte in FileHandle.standardInput.bytes {
                if byte != 10 {
                    if line.count < limit {
                        line.append(byte)
                    } else {
                        overflow = true
                    }
                    continue
                }
                await render(Self.parseLine(line, overflow: overflow), testing: testing)
                line.removeAll(keepingCapacity: true)
                overflow = false
            }
            if overflow || !line.isEmpty {
                await render(Self.parseLine(line, overflow: overflow), testing: testing)
            }
        } catch { exit(1) }
        exit(0)
    }

    /// 超限直接判无效，否则复用 Presence.parse 严格解析。
    private nonisolated static func parseLine(_ line: Data, overflow: Bool) -> Presence? {
        guard !overflow, let presence = try? Presence.parse(line) else { return nil }
        return presence
    }

    /// 主线程应用一份快照，自检从已经更新的表格读取结果。
    private func render(_ incoming: Presence?, testing: Bool) {
        snapshot = incoming
        refresh()
        guard testing else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        if let incoming {
            let online = incoming.devices.filter(\.online).count
            guard table.numberOfRows == incoming.devices.count else { exit(2) }
            filter.selectedSegment = PresenceFilter.modeOnline
            modeChanged()
            guard table.numberOfRows == online else { exit(2) }
            filter.selectedSegment = PresenceFilter.modeAll
            modeChanged()
            print("PRESENCE total=\(table.numberOfRows) online=\(online)")
        } else {
            guard table.numberOfRows == 0 else { exit(2) }
            print("PRESENCE unavailable")
        }
        fflush(stdout)
    }

    /// 重算汇总与列表；无效或清空状态时显示占位说明。
    private func refresh() {
        guard let snapshot else {
            rows = []
            table.reloadData()
            summary.stringValue = "暂无有效监测数据"
            return
        }
        rows = PresenceFilter.rows(snapshot, query: query, mode: mode)
        table.reloadData()
        let online = snapshot.devices.filter(\.online).count
        let samples = snapshot.devices.reduce(0) { $0 + $1.samples }
        let latest = snapshot.devices.map(\.lastSeenMS).max()
            .map { clock.string(from: Date(timeIntervalSince1970: Double($0) / 1000)) } ?? "—"
        summary.stringValue = "在线 \(online) / \(snapshot.devices.count) · 最近上报 \(latest) · 样本 \(samples)"
    }

    @objc private func queryChanged() {
        query = search.stringValue
        refresh()
    }

    @objc private func modeChanged() {
        mode = filter.selectedSegment
        refresh()
    }

    // MARK: 界面

    /// 组装中文监测界面：汇总行、搜索与筛选控件、设备列表。
    private func assemble() {
        let scroll = NSScrollView()
        table.frame = scroll.contentView.bounds
        table.autoresizingMask = [.width]
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let controls = NSStackView(views: [search, filter])
        controls.orientation = .horizontal
        controls.spacing = 10
        controls.distribution = .fill
        let stack = NSStackView(views: [summary, controls, scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.distribution = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        let root = window.contentView!
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
            controls.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 160)
        ])
        window.center()
        root.layoutSubtreeIfNeeded()
        table.sizeLastColumnToFit()
    }

    // MARK: 列表

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: Self.rowIdentifier, owner: nil) as? NSTableCellView
            ?? Self.makeRowCell()
        let device = rows[row]
        let state = device.online ? "● 在线" : "○ 离线"
        let seen = clock.string(from: Date(timeIntervalSince1970: Double(device.lastSeenMS) / 1000))
        cell.textField?.stringValue = "\(state)  \(device.id)  \(device.platform)/\(device.architecture)  最近 \(seen)  样本 \(device.samples)"
        cell.textField?.textColor = device.online ? .labelColor : .secondaryLabelColor
        cell.toolTip = cell.textField?.stringValue
        return cell
    }

    /// 单行设备单元格：等宽字体一行展示状态、ID、平台架构、最近上报与样本数。
    private static func makeRowCell() -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = rowIdentifier
        let field = NSTextField(labelWithString: "")
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.lineBreakMode = .byTruncatingMiddle
        field.textColor = .labelColor
        cell.textField = field
        cell.addSubview(field)
        field.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            field.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -6),
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}
