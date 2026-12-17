import AppKit
import CryptoKit

@MainActor
final class InventoryEditor: NSObject, NSWindowDelegate, NSTableViewDataSource,
    NSTableViewDelegate, NSSearchFieldDelegate, NSTextViewDelegate {
    private let store: NotesStore
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 870, height: 590),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
    private let table = NSTableView()
    private let search = NSSearchField()
    private let name = NSTextField()
    private let group = NSTextField()
    private let note = NSTextView()
    private let status = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let title = NSTextField(labelWithString: "")
    private let removeButton = NSButton()
    private let history = NSButton(title: "设备详情与历史…", target: nil, action: nil)
    private let saveButton = NSButton()
    private var records: [LocalRecord] = []
    private var visible: [LocalRecord] = []
    private var selectedID: UUID?
    private var refreshing = false
    private var opened = false

    init(store: NotesStore) {
        self.store = store
        super.init()
        window.title = "设备清单与本机笔记"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 720, height: 470)
        window.isRestorable = false
        window.delegate = self
        window.center()
        buildUI()
    }

    func show() {
        if !opened {
            do {
                let loaded = try store.load()
                guard Set(loaded.map(\.id)).count == loaded.count else {
                    alert("笔记标识重复，无法编辑。已保留原文件。")
                    return
                }
                records = loaded
                search.stringValue = ""
                display(records.first, message: "仅保存在这台 Mac 上")
            } catch {
                alert("无法读取本机笔记。请检查存储权限或备份，原文件未被覆盖。")
                return
            }
        }
        opened = true
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    private func buildUI() {
        let root = NSStackView()
        root.orientation = .horizontal
        root.alignment = .top
        root.spacing = 22
        root.translatesAutoresizingMaskIntoConstraints = false
        let content = window.contentView!
        content.addSubview(root)
        let left = NSStackView(), right = NSStackView()
        for column in [left, right] {
            column.orientation = .vertical
            column.alignment = .leading
            column.spacing = 10
            root.addArrangedSubview(column)
            column.heightAnchor.constraint(equalTo: root.heightAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            left.widthAnchor.constraint(equalToConstant: 245)
        ])
        func add(_ view: NSView, to column: NSStackView) {
            column.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }

        let create = NSButton(title: "新建笔记", target: self, action: #selector(createNote))
        let top = NSStackView(views: [count, NSView(), create])
        add(top, to: left)
        let load = NSButton(title: "导入签名清单…", target: self, action: #selector(importAsset))
        add(load, to: left)
        history.target = self
        history.action = #selector(showAsset)
        add(history, to: left)
        search.placeholderString = "名称、分组、备注或指纹"
        search.delegate = self
        add(search, to: left)
        let list = NSScrollView()
        list.borderType = .bezelBorder
        list.hasVerticalScroller = true
        table.headerView = nil
        table.rowHeight = 30
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.addTableColumn(NSTableColumn(identifier: .init("records")))
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("本机笔记列表")
        list.documentView = table
        add(list, to: left)

        title.font = .systemFont(ofSize: 19, weight: .semibold)
        add(title, to: right)
        for (field, label) in [(name, "名称"), (group, "分组")] {
            right.addArrangedSubview(NSTextField(labelWithString: label))
            field.delegate = self
            field.setAccessibilityLabel(label)
            field.cell?.isScrollable = true
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            add(field, to: right)
        }
        name.placeholderString = "必填"
        group.placeholderString = "选填"
        right.addArrangedSubview(NSTextField(labelWithString: "备注"))
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        note.isRichText = false
        note.importsGraphics = false
        note.allowsUndo = false
        note.isAutomaticLinkDetectionEnabled = false
        note.isAutomaticDataDetectionEnabled = false
        note.isContinuousSpellCheckingEnabled = false
        note.isAutomaticTextCompletionEnabled = false
        note.isVerticallyResizable = true
        note.isHorizontallyResizable = false
        note.autoresizingMask = [.width]
        note.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        note.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        note.textContainer?.widthTracksTextView = true
        note.textContainerInset = NSSize(width: 6, height: 6)
        note.font = .systemFont(ofSize: 14)
        note.delegate = self
        note.setAccessibilityLabel("备注")
        scroll.documentView = note
        add(scroll, to: right)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        add(status, to: right)
        removeButton.title = "删除笔记…"
        removeButton.bezelStyle = .rounded
        removeButton.target = self
        removeButton.action = #selector(removeNote)
        saveButton.title = "保存"
        saveButton.bezelStyle = .rounded
        saveButton.target = self
        saveButton.action = #selector(saveNote)
        saveButton.keyEquivalent = "s"
        saveButton.keyEquivalentModifierMask = .command
        let reset = NSButton(title: "还原", target: self, action: #selector(revert))
        add(NSStackView(views: [removeButton, NSView(), reset, saveButton]), to: right)
    }

    private var original: LocalRecord? { records.first { $0.id == selectedID } }
    private var dirty: Bool {
        name.stringValue != (original?.name ?? "") ||
        group.stringValue != (original?.group ?? "") ||
        note.string != (original?.note ?? "")
    }

    private func display(_ record: LocalRecord?, message: String) {
        selectedID = record?.id
        name.stringValue = record?.name ?? ""
        group.stringValue = record?.group ?? ""
        note.string = record?.note ?? ""
        history.isEnabled = record?.asset != nil
        title.stringValue = record?.asset.map { "离线清单 · " + $0.state.rawValue } ?? (record == nil ? "新建本机笔记" : "编辑本机笔记")
        updateState()
        status.stringValue = message
        refresh()
    }

    private func refresh() {
        refreshing = true
        defer { refreshing = false }
        let q = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        visible = records.filter { row in
            q.isEmpty || [row.name, row.group, row.note, row.asset?.fingerprint ?? ""].contains { $0.localizedCaseInsensitiveContains(q) }
        }
        count.stringValue = "记录 \(visible.count) / \(records.count)"
        table.reloadData()
        if let index = visible.firstIndex(where: { $0.id == selectedID }) {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            table.scrollRowToVisible(index)
        } else {
            table.deselectAll(nil)
        }
    }

    private func updateState() {
        let changed = dirty
        saveButton.isEnabled = changed
        removeButton.isEnabled = selectedID != nil && !changed
        window.isDocumentEdited = changed
        status.stringValue = changed ? "有未保存的更改" : "仅保存在这台 Mac 上"
    }

    func controlTextDidChange(_ notification: Notification) {
        if notification.object as? NSSearchField === search { refresh() }
        else { updateState() }
    }
    func textDidChange(_ notification: Notification) { updateState() }

    func numberOfRows(in tableView: NSTableView) -> Int { visible.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let record = visible[row]
        let prefix: String
        if let asset = record.asset {
            if asset.state != .enabled { prefix = "[\(asset.state.rawValue)] " }
            else if asset.reviewHours > 0, let last = asset.samples.last,
                    Date().timeIntervalSince(last.reported) >= Double(asset.reviewHours)*3600 { prefix = "[待复查] " }
            else { prefix = "✓ " }
        } else { prefix = "" }
        let label = NSTextField(labelWithString: prefix + (record.group.isEmpty ? record.name : "\(record.name) · \(record.group)"))
        label.lineBreakMode = .byTruncatingTail
        return label
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !refreshing else { return }
        guard visible.indices.contains(table.selectedRow) else { refresh(); return }
        let record = visible[table.selectedRow]
        guard record.id != selectedID else { return }
        guard mayLeave() else { refresh(); return }
        display(record, message: "仅保存在这台 Mac 上")
    }

    private func alert(_ text: String) {
        let box = NSAlert()
        box.messageText = text
        box.runModal()
    }

    private func mayLeave() -> Bool {
        guard dirty else { return true }
        let box = NSAlert()
        box.messageText = "是否保存本机笔记的更改？"
        box.addButton(withTitle: "保存")
        box.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        box.addButton(withTitle: "放弃更改")
        switch box.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func canTerminate() -> Bool {
        !opened || mayLeave()
    }
    func prepareForRestore(damaged: Bool) -> Bool {
        guard canTerminate() else { return false }
        if !opened && !damaged {
            do { _ = try store.load() }
            catch { alert(error.localizedDescription); return false }
        }
        return true
    }
    func reloadAfterRestore() {
        guard opened else { return }
        do {
            let loaded = try store.load()
            guard Set(loaded.map(\.id)).count == loaded.count else {
                window.close()
                alert("笔记标识重复，编辑窗口已关闭。")
                return
            }
            records = loaded
            search.stringValue = ""
            display(original ?? records.first, message: "已重新加载恢复的笔记")
        } catch {
            window.close()
            alert("无法重新加载笔记，编辑窗口已关闭。")
        }
    }
    func windowWillClose(_ notification: Notification) { opened = false }
    func windowShouldClose(_ sender: NSWindow) -> Bool { mayLeave() }

    @objc private func createNote() {
        guard mayLeave() else { return }
        search.stringValue = ""
        display(nil, message: "只记录本机资料，不会注册设备")
        window.makeFirstResponder(name)
    }
    @objc private func revert() {
        guard dirty else { return }
        let box = NSAlert()
        box.messageText = "放弃当前未保存的更改？"
        box.addButton(withTitle: "取消")
        box.addButton(withTitle: "放弃更改")
        if box.runModal() == .alertSecondButtonReturn {
            display(original, message: "已还原")
        }
    }
    private func persist(_ next: [LocalRecord]) -> Bool {
        do {
            try store.replace(next)
            records = next
            return true
        } catch {
            alert("未能保存。更改仍保留在窗口内。" + error.localizedDescription)
            return false
        }
    }
    @objc private func saveNote() { _ = save() }
    private func save() -> Bool {
        let trimmed = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            alert("请输入笔记名称。")
            window.makeFirstResponder(name)
            return false
        }
        let trimmedGroup = group.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.count <= 256 && trimmedGroup.utf8.count <= 256 && note.string.utf8.count <= 4096 else {
            alert("按 UTF-8 计算，名称和分组各限 256 字节，备注限 4096 字节。请缩短内容后再保存。")
            return false
        }
        let row = LocalRecord(id: selectedID ?? UUID(), name: trimmed,
                              group: trimmedGroup,
                              note: note.string, asset: original?.asset)
        var next = records
        if let index = next.firstIndex(where: { $0.id == row.id }) { next[index] = row }
        else { next.append(row) }
        guard persist(next) else { return false }
        search.stringValue = ""
        display(row, message: "已保存到本机")
        return true
    }
    @objc private func removeNote() {
        guard !dirty, let current = original else { return }
        let box = NSAlert()
        box.messageText = "删除“\(current.name)”的本机笔记？"
        box.informativeText = "删除会清除本机记录、历史和指纹信任，包括撤销标记。再次导入需重新核对。此操作无法撤销。"
        box.addButton(withTitle: "取消")
        box.addButton(withTitle: "删除笔记")
        guard box.runModal() == .alertSecondButtonReturn else { return }
        if persist(records.filter { $0.id != current.id }) {
            display(records.first, message: "已删除本机笔记")
        }
    }
}


extension InventoryEditor {
    // Exercise native controls with an ephemeral key and no user data.
    static func checkLocalUI() -> Bool {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let key = SymmetricKey(size: .bits256)
        let local = NotesStore(file: root.appendingPathComponent("ui.npsnotes")) { _ in key }
        let instance = InventoryEditor(store: local)
        do {
            instance.records = try local.load()
            instance.display(nil, message: "")
            instance.name.stringValue = "单元测试"
            instance.group.stringValue = "示例"
            instance.note.string = "本地资料"
            instance.updateState()
            guard instance.saveButton.isEnabled, instance.save(), !instance.dirty,
                  let id = instance.selectedID else { return false }
            instance.window.contentView?.layoutSubtreeIfNeeded()
            guard instance.table.numberOfRows == 1, instance.name.frame.width > 80 else { return false }
            instance.search.stringValue = "不存在"
            instance.refresh()
            guard instance.table.numberOfRows == 0 else { return false }
            instance.search.stringValue = "示例"
            instance.refresh()
            guard instance.table.numberOfRows == 1 else { return false }
            instance.name.stringValue = "更新"
            guard instance.save(), instance.selectedID == id else { return false }
            let saved = try local.load()
            return saved.count == 1 && saved.first?.name == "更新"
        } catch { return false }
    }
}

extension InventoryEditor {
    @objc private func importAsset() {
        guard mayLeave() else { return }
        let panel = NSOpenPanel()
        panel.title = "选择设备导出的签名清单"
        panel.allowedContentTypes = [.json]
        panel.resolvesAliases = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let signed = try SignedInventory.parse(StatusView.read(url), now: Date())
            var confirmed: String?
            if !records.contains(where: { $0.asset?.fingerprint == signed.fingerprint }) {
                let box = NSAlert()
                box.messageText = "首次登记 · 请核对设备指纹"
                box.informativeText = """
                \(signed.snapshot.platform) / \(signed.snapshot.architecture)
                请粘贴从设备上独立取得的 64 位指纹。请勿粘贴私钥。
                报告仅说明采集时的系统信息，不能证明设备当前在线。
                """
                let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 500, height: 26))
                field.setAccessibilityLabel("设备公钥指纹")
                box.accessoryView = field
                box.window.initialFirstResponder = field
                box.addButton(withTitle: "核对并保存")
                box.addButton(withTitle: "取消")
                guard box.runModal() == .alertFirstButtonReturn else { return }
                confirmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let result = try LocalRecord.adding(signed, to: records, confirmed: confirmed)
            guard persist(result.rows) else { return }
            search.stringValue = ""
            display(result.selected, message: "已验证文件签名 · 上报于 " + signed.snapshot.reportedAt.formatted())
        } catch let error as AssetIssue {
            alert(error.localizedDescription)
        } catch { alert("无法导入。请核对本地文件、签名、内容和设备时间。") }
    }

    @objc private func showAsset() {
        guard mayLeave(), var row = original, var asset = row.asset, let last = asset.samples.last else { return }
        let box = NSAlert()
        box.messageText = row.name + " · 离线资料"
        box.informativeText = "\(last.platform) / \(last.architecture) · \(asset.state.rawValue) · \(asset.nextReview(now: Date()))\n复查间隔仅用于本机提示，0 表示关闭。"
        let stack = NSStackView(frame: NSRect(x: 0, y: 0, width: 560, height: 310))
        stack.orientation = .vertical
        stack.alignment = .leading
        let options = NSPopUpButton()
        let states: [Asset.State] = [.enabled,.paused,.revoked]
        options.addItems(withTitles: states.map(\.rawValue))
        options.selectItem(withTitle: asset.state.rawValue)
        let hours = NSTextField(string: String(asset.reviewHours))
        hours.widthAnchor.constraint(equalToConstant: 70).isActive = true
        options.isEnabled = asset.state != .revoked
        hours.isEnabled = options.isEnabled
        stack.addArrangedSubview(NSStackView(views: [options, NSTextField(labelWithString:"每隔"),hours,NSTextField(labelWithString:"小时复查（0–8760）")]))
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 535, height: 235))
        text.isEditable = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        let samples = asset.samples.reversed().map {
            "\($0.reported.ISO8601Format())  \($0.platform) / \($0.architecture)\n    导入于 \($0.imported.ISO8601Format())"
        }
        text.string = (["公钥指纹",asset.fingerprint,"","采集记录（UTC，最多 32 条）"] + samples + ["","本机操作（最多 32 条）"] + Array(asset.events.reversed())).joined(separator:"\n")
        scroll.documentView = text
        stack.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalToConstant: 560).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 264).isActive = true
        box.accessoryView = stack
        box.addButton(withTitle: asset.state == .revoked ? "关闭" : "保存设置")
        if options.isEnabled { box.addButton(withTitle: "取消") }
        guard box.runModal() == .alertFirstButtonReturn, options.isEnabled else { return }
        guard let h = Int(hours.stringValue), (0...8760).contains(h) else { alert("请输入 0 至 8760 的整数。"); return }
        let next = states[options.indexOfSelectedItem]
        if next == .revoked {
            let confirm = NSAlert()
            confirm.messageText = "撤销此记录的导入信任？"
            confirm.informativeText = "撤销后本记录不能恢复接收。此操作只影响这台 Mac。"
            confirm.addButton(withTitle:"取消")
            confirm.addButton(withTitle:"撤销")
            guard confirm.runModal() == .alertSecondButtonReturn else { return }
        }
        do {
            try asset.configure(next, hours: h)
            row.asset = asset
            guard persist(records.map { $0.id == row.id ? row : $0 }) else { return }
            display(row, message: asset.nextReview(now: Date()))
        } catch { alert(error.localizedDescription) }
    }
}
