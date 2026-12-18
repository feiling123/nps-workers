import AppKit

@main
@MainActor
final class Preview: NSObject, NSApplicationDelegate {
    private var capture: CaptureWindow?
    private var presence: PresenceWindow?
    private lazy var statusView = StatusView()
    private lazy var proxyWindow = ProxyWindow(list: .shared)
    private lazy var adminWindow = AdminWindow()
    private let notes = NotesStore()
    private lazy var editor = InventoryEditor(store: notes)
    private let testing = CommandLine.arguments.contains("--smoke-test")

    static func main() {
        let app = NSApplication.shared
        let controller = Preview()
        app.delegate = controller
        app.setActivationPolicy(controller.testing ? .accessory : .regular)
        withExtendedLifetime(controller) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appMenu = NSMenu()
        let item = NSMenuItem()
        menu.addItem(item)
        item.submenu = appMenu
        appMenu.addItem(withTitle: "退出 NPS Management", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let files = NSMenu(title: "本机资料")
        let fileItem = NSMenuItem(title: "本机资料", action: nil, keyEquivalent: "")
        menu.addItem(fileItem)
        fileItem.submenu = files
        files.addItem(withTitle: "设备状态报告…", action: #selector(showReport), keyEquivalent: "o").target = self
        files.addItem(withTitle: "显示管理窗口", action: #selector(showAdmin), keyEquivalent: "d").target = self
        files.addItem(withTitle: "网络代理…", action: #selector(showProxy), keyEquivalent: "p").target = self
        files.addItem(withTitle: "导出离线清单工具…", action: #selector(exportTool), keyEquivalent: "").target = self
        files.addItem(withTitle: "设备笔记", action: #selector(showNotes), keyEquivalent: "n").target = self
        files.addItem(withTitle: "导出已保存的加密备份…", action: #selector(exportNotes), keyEquivalent: "").target = self
        files.addItem(withTitle: "恢复加密备份…", action: #selector(restoreNotes), keyEquivalent: "").target = self
        files.addItem(withTitle: "创建 30 天离线恢复包…", action: #selector(savePortable), keyEquivalent: "").target = self
        files.addItem(withTitle: "恢复到空清单…", action: #selector(loadPortable), keyEquivalent: "").target = self
        files.addItem(.separator())
        files.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = NSMenu()
        let editItem = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        menu.addItem(editItem)
        editItem.submenu = edit
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = menu

        if let index = CommandLine.arguments.firstIndex(of: "--local-admin") {
            files.removeAllItems()
            guard CommandLine.arguments.indices.contains(index + 1),
                  let port = UInt16(CommandLine.arguments[index + 1]), port > 1023,
                  isatty(STDIN_FILENO) == 0, let key = readLine(), key.utf8.count == 64 else { exit(2) }
            // R12F：--admin-path 透传——额外的 / 开头参数或 ADMIN_PATH 环境变量
            // 指定自定义管理前缀（与 admin-client-check.mjs 的传参约定一致）。
            var adminPath = "/admin"
            if let next = CommandLine.arguments.indices.contains(index + 2) ? CommandLine.arguments[index + 2] : nil,
               next.hasPrefix("/") {
                adminPath = next
            } else if let env = ProcessInfo.processInfo.environment["ADMIN_PATH"], !env.isEmpty {
                adminPath = env
            }
            adminWindow = AdminWindow(localPort: port, adminPath: adminPath)
            adminWindow.startDemo(key: key, testing: testing)
            return
        }

        if CommandLine.arguments.contains("--presence") {
            files.removeAllItems()
            let session = PresenceWindow()
            presence = session
            session.start(testing: testing)
            return
        }
        if CommandLine.arguments.contains("--local-capture") {
            files.removeAllItems()
            let session = CaptureWindow()
            capture = session
            session.start(testing: testing)
            return
        }

        // R12I：主窗口「本机」分区入口（打开既有窗口；菜单与快捷键全部保留）。
        adminWindow.hub.showNotes = { [weak self] in self?.editor.show() }
        adminWindow.hub.showReport = { [weak self] in self?.statusView.show() }
        adminWindow.hub.showCapture = { [weak self] in self?.openCaptureWindow() }
        adminWindow.hub.showTool = { ToolExport.show() }

        // R12H：主窗口即管理端（SwiftUI 原生窗口），不再加载 WKWebView 离线快照。
        if testing {
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
                print("FAIL: smoke timed out")
                exit(2)
            }
            Task { await self.runSmokeSequence() }
        } else {
            adminWindow.show()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func showReport() { statusView.show() }
    @objc private func showAdmin() { adminWindow.show() }
    @objc private func showProxy() { proxyWindow.show() }

    /// R12I：主窗口「本机采集」入口——打开既有的前台采集窗口。
    private func openCaptureWindow() {
        guard capture == nil else { return }
        let session = CaptureWindow()
        capture = session
        session.start(testing: false)
    }
    @objc private func savePortable() {
        guard editor.canTerminate() else { return }
        // Use a separate store so exporting cannot advance a stale editor revision.
        ArchiveUI.portableExport(store: NotesStore())
    }
    @objc private func loadPortable() {
        guard editor.canTerminate() else { return }
        if ArchiveUI.portableRestore(store: NotesStore()) { editor.reloadAfterRestore() }
    }
    @objc private func exportTool() { ToolExport.show() }
    @objc private func showNotes() { editor.show() }
    @objc private func exportNotes() { ArchiveUI.exportCopy(store: notes) }
    @objc private func restoreNotes() {
        do {
            let damage = try notes.damagedRevision()
            guard editor.prepareForRestore(damaged: damage != nil) else { return }
            if ArchiveUI.restoreCopy(store: notes, damaged: damage) { editor.reloadAfterRestore() }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        capture != nil || presence != nil || CommandLine.arguments.contains("--local-admin") || editor.canTerminate() ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// R12H 冒烟：管理端起始空态 → 合成桩连接与列表渲染 → 离线工具、
    /// 代理三配置、状态报告、笔记 UI；不再包含任何 WebKit 断言。
    private func runSmokeSequence() async {
        adminWindow.show(testing: true)
        guard adminWindow.rows.isEmpty, !adminWindow.connected, adminWindow.token.isEmpty else {
            print("FAIL: management window initial state")
            exit(1)
        }
        print("PASS: management window starts disconnected with empty list")
        do { try ToolExport.check() } catch { print("FAIL: bundled offline tools"); exit(1) }
        print("PASS: bundled offline tools")
        await AdminWindow.smokeStubConnection()
        guard proxyWindow.checkUI() else { print("FAIL: proxy window"); exit(1) }
        print("PASS: three proxy profiles, switch, remove and window cleanup")
        guard StatusView.checkUI() else { print("FAIL: native status view"); exit(1) }
        print("PASS: native status report")
        guard InventoryEditor.checkLocalUI() else { print("FAIL: native notes"); exit(1) }
        print("PASS: native notes UI with isolated fixture")
        exit(0)
    }
}
