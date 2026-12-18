import AppKit

@main
@MainActor
final class Preview: NSObject, NSApplicationDelegate {
    private lazy var proxyWindow = ProxyWindow(list: .shared)
    private lazy var adminWindow = AdminWindow()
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
        let demo = CommandLine.arguments.contains("--local-admin")
        if !testing && !demo {
            AppSettings.shared.theme.apply()
            appMenu.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",").target = self
            appMenu.addItem(.separator())
        }
        appMenu.addItem(withTitle: "退出 NPS Management", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let files = NSMenu(title: "本机资料")
        let fileItem = NSMenuItem(title: "本机资料", action: nil, keyEquivalent: "")
        menu.addItem(fileItem)
        fileItem.submenu = files
        files.addItem(withTitle: "显示管理窗口", action: #selector(showAdmin), keyEquivalent: "d").target = self
        files.addItem(withTitle: "网络代理…", action: #selector(showProxy), keyEquivalent: "p").target = self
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

        // R12K：本机离线功能（笔记、状态报告、本机采集、监测、离线清单工具）
        // 已全部删除；应用聚焦设备管理（主窗口）、本机代理与钥匙串密钥。
        if testing {
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
                print("FAIL: smoke timed out")
                exit(2)
            }
            Task { await self.runSmokeSequence() }
        } else {
            adminWindow.show()
            adminWindow.restoreLogin()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func showSettings() {
        adminWindow.show()
        adminWindow.showingSettings = true
    }

    @objc private func showAdmin() { adminWindow.show() }
    @objc private func showProxy() { proxyWindow.show() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// R12K 冒烟：管理主窗口（空态 + 合成桩连接与无感刷新）→ 钥匙串
    /// 存取检查（内存实现）→ 代理三配置（R12J 语义）。
    private func runSmokeSequence() async {
        adminWindow.show(testing: true)
        guard adminWindow.rows.isEmpty, !adminWindow.connected, adminWindow.token.isEmpty else {
            print("FAIL: management window initial state")
            exit(1)
        }
        print("PASS: management window starts disconnected with empty list")
        await AdminWindow.smokeStubConnection()
        AdminWindow.smokeKeyStoreCheck()
        guard proxyWindow.checkUI() else { print("FAIL: proxy window"); exit(1) }
        print("PASS: three proxy profiles, switch, remove and window cleanup")
        exit(0)
    }
}
