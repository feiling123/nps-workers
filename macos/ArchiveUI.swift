import AppKit
import CryptoKit
import UniformTypeIdentifiers

@MainActor
enum ArchiveUI {
    private static let suffix = "npsnotes"
    private static let restriction = "备份仅能在这台 Mac 上使用原有的钥匙串密钥恢复。备份不含密钥，密钥丢失后无法解密。"

    private static func configure(_ panel: NSSavePanel) {
        if let type = UTType(filenameExtension: suffix, conformingTo: .data) {
            panel.allowedContentTypes = [type]
        }
        panel.allowsOtherFileTypes = false
        panel.isExtensionHidden = false
        panel.canSelectHiddenExtension = false
    }

    private static func notice(_ title: String, _ text: String, warning: Bool = true) {
        let alert = NSAlert()
        alert.alertStyle = warning ? .warning : .informational
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    private static func validURL(_ url: URL, writing: Bool) -> Bool {
        guard url.isFileURL, url.pathExtension.lowercased() == suffix else { return false }
        let target = writing ? url.deletingLastPathComponent() : url
        guard let info = try? target.resourceValues(forKeys: [
            .volumeIsLocalKey, .isSymbolicLinkKey, .isRegularFileKey, .isUbiquitousItemKey
        ]) else { return false }
        return info.volumeIsLocal == true && info.isSymbolicLink != true &&
            info.isUbiquitousItem != true && (writing || info.isRegularFile == true)
    }

    static func exportCopy(store: NotesStore) {
        let panel = NSSavePanel()
        configure(panel)
        panel.title = "导出加密备份"
        panel.prompt = "导出"
        panel.message = restriction + "请选择未同步到云端的本地目录和新文件名。"
        panel.nameFieldStringValue = "NPS-\(Int(Date().timeIntervalSince1970)).\(suffix)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard validURL(url, writing: true) else {
            notice("无法使用此位置", "请在本地目录中创建 .npsnotes 文件。")
            return
        }
        guard !FileManager.default.fileExists(atPath: url.path) else {
            notice("文件已存在", "备份不会覆盖现有文件。请换一个文件名。")
            return
        }
        do {
            try store.exportCopy(to: url)
            notice("已导出加密备份", restriction, warning: false)
        } catch {
            notice("导出失败", "请检查本地资料、钥匙串访问权限和目录写入权限，再使用新文件名重试。")
        }
    }

    static func restoreCopy(store: NotesStore, damaged: SHA256.Digest? = nil) -> Bool {
        let panel = NSOpenPanel()
        configure(panel)
        panel.title = "恢复加密备份"
        panel.prompt = "验证备份"
        panel.message = restriction + "验证通过后还需要确认替换。"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        guard validURL(url, writing: false) else {
            notice("无法使用此文件", "请选择本地 .npsnotes 备份原件。")
            return false
        }
        let archive: (bytes: Data, rows: [LocalRecord])
        do {
            archive = try store.verifiedArchive(url)
        } catch {
            notice("备份验证失败", "请检查文件完整性和访问权限。" + restriction)
            return false
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "用备份替换全部本地记录？"
        let records = archive.rows
        let count = records.isEmpty ? "此备份为空，恢复将清空本地记录。" : "备份含 \(records.count) 条记录，恢复时不会与当前记录合并。"
        alert.informativeText = count + "此操作无法撤销。如需保留当前资料，请先取消并另行导出。"
        if damaged != nil {
            alert.messageText = "保留损坏文件并恢复备份？"
            alert.informativeText = count + "当前文件无法解密。将先在应用支持目录中保留原文件副本，确认写入成功后再替换。"
        }
        alert.addButton(withTitle: "取消").keyEquivalent = "\r"
        let replace = alert.addButton(withTitle: "替换全部记录")
        replace.hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return false }
        do {
            // Apply exactly the inspected records, even if the file has changed.
            if let damaged {
                let original = try store.recoverDamaged(from: archive.bytes, expected: damaged)
                notice("已恢复笔记并保留原件", original.path, warning: false)
            } else {
                try store.replace(records)
            }
            return true
        } catch {
            notice("恢复失败", "未能替换本地记录。请检查存储空间与访问权限。")
            return false
        }
    }
}

extension ArchiveUI {
    static func portableExport(store: NotesStore) {
        do {
            let rows = try store.load()
            guard !rows.isEmpty else { notice("没有可导出的记录", "请先保存设备或笔记。"); return }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "Inventory.npsrecovery"
            panel.message = "仅导出已保存的资料。恢复包有效期为 30 天，恢复码须另行保管。"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            let folder = try url.deletingLastPathComponent().resourceValues(forKeys: [.volumeIsLocalKey,.isUbiquitousItemKey])
            guard folder.volumeIsLocal == true, folder.isUbiquitousItem != true else { throw NotesError.invalid }
            let pack = try Recovery.seal(rows, now: Date())
            try pack.archive.write(to: url, options: .withoutOverwriting)
            let box = NSAlert()
            box.messageText = "请单独保存恢复码"
            box.informativeText = "恢复码只显示一次。请保存在密码管理器中，切勿与恢复包放在一起。恢复包不含 NPC 私钥。"
            let field = NSTextField(labelWithString: pack.code)
            field.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
            field.isSelectable = true
            field.sizeToFit()
            box.accessoryView = field
            box.addButton(withTitle:"我已保存恢复码")
            box.runModal()
            field.stringValue = ""
        } catch { notice("未能导出恢复包", "请选择新的本地文件名，并检查磁盘权限。") }
    }

    static func portableRestore(store: NotesStore) -> Bool {
        do {
            guard try store.load().isEmpty else {
                notice("本机已有资料", "跨机恢复只允许写入空清单，以免覆盖记录。")
                return false
            }
            let panel = NSOpenPanel()
            panel.title = "选择离线恢复包"
            panel.resolvesAliases = false
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            let data = try store.readRecovery(url)
            let box = NSAlert()
            box.messageText = "输入单独保存的恢复码"
            box.informativeText = "仅导入你自己创建的恢复包。"
            let code = NSSecureTextField(frame:NSRect(x:0,y:0,width:390,height:24))
            box.accessoryView = code
            box.window.initialFirstResponder = code
            box.addButton(withTitle:"核对")
            box.addButton(withTitle:"取消")
            defer { code.stringValue = "" }
            guard box.runModal() == .alertFirstButtonReturn else { return false }
            let rows = try Recovery.open(data, code:code.stringValue.trimmingCharacters(in:.whitespacesAndNewlines), now: Date())
            guard !rows.isEmpty else { throw NotesError.invalid }
            let confirm = NSAlert()
            confirm.messageText = "在这台 Mac 上恢复 \(rows.count) 条记录？"
            confirm.informativeText = "资料将用本机钥匙串重新加密。恢复的是导出时的快照，请重新核对之后的撤销和变更。"
            confirm.addButton(withTitle:"取消")
            confirm.addButton(withTitle:"恢复")
            guard confirm.runModal() == .alertSecondButtonReturn else { return false }
            try store.replace(rows)
            notice("恢复成功", "已用本机密钥保存资料。", warning:false)
            return true
        } catch { notice("未能恢复", "请检查本地文件、恢复码、30 天有效期和本机资料是否已变化。"); return false }
    }
}
