import AppKit
import WebKit

@main
@MainActor
final class Preview: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    private var capture: CaptureWindow?
    private var presence: PresenceWindow?
    private var window: NSWindow!
    private var browser: WKWebView!
    private lazy var statusView = StatusView()
    private lazy var proxyWindow = ProxyWindow()
    private lazy var adminWindow = AdminWindow()
    private let notes = NotesStore()
    private lazy var editor = InventoryEditor(store: notes)
    private var awaitingDocument = true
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
        files.addItem(withTitle: "中继设备管理…", action: #selector(showAdmin), keyEquivalent: "d").target = self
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

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        browser = WKWebView(frame: .zero, configuration: config)
        browser.navigationDelegate = self
        browser.allowsBackForwardNavigationGestures = false
        browser.allowsLinkPreview = false
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "NPS Management · 离线预览"
        let shortcut = NSButton(title: "设备清单与笔记   ⌘N", target: self, action: #selector(showNotes))
        let itemButton = NSTitlebarAccessoryViewController()
        itemButton.layoutAttribute = .right
        shortcut.sizeToFit()
        itemButton.view = shortcut
        window.addTitlebarAccessoryViewController(itemButton)
        let proxyShortcut = NSButton(title: "网络代理   ⌘P", target: self, action: #selector(showProxy))
        let proxyButton = NSTitlebarAccessoryViewController()
        proxyButton.layoutAttribute = .right
        proxyShortcut.sizeToFit()
        proxyButton.view = proxyShortcut
        window.addTitlebarAccessoryViewController(proxyButton)
        window.contentView = browser
        window.minSize = NSSize(width: 380, height: 400)
        window.center()
        if testing {
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
                print("FAIL: WebKit timed out")
                exit(2)
            }
        } else {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }

        guard let resource = Bundle.main.url(forResource: "dashboard", withExtension: "html"),
              let html = try? String(contentsOf: resource, encoding: .utf8),
              let head = html.range(of: "<html lang=\"zh-CN\">") else {
            showError()
            return
        }
        // Use a document without a file URL. No read access to the bundle or its parent.
        var document = html
        let policy = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; base-uri 'none'; form-action 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'\">"
        document.insert(contentsOf: policy, at: head.upperBound)
        browser.loadHTMLString(document, baseURL: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let initial = awaitingDocument && action.targetFrame?.isMainFrame == true &&
            action.navigationType == .other && action.request.url?.absoluteString == "about:blank"
        if initial { awaitingDocument = false }
        decisionHandler(initial ? .allow : .cancel)
    }

    @objc private func showReport() { statusView.show() }
    @objc private func showAdmin() { adminWindow.show() }
    @objc private func showProxy() { proxyWindow.show() }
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

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard testing else { return }
        let script = """
        (() => {
          const count = () => document.querySelectorAll('#inventory tbody tr:not([hidden])').length;
          const total=count();
          if (![0,1,5,30].includes(total)) return 'missing inventory';
          if (total === 0) {
            // 空清单构建：无合成设备，空态提示可见，无 demo 痕迹。
            if (document.querySelector('#empty').hidden) return 'empty state';
            if (document.body.innerText.includes('demo-')) return 'demo residue';
          } else {
            const input=document.querySelector('#search');
            input.value='demo-01'; input.dispatchEvent(new Event('input'));
            if (count() !== 1) return 'filter';
            document.querySelector('#inventory tr:not([hidden]) .device').click();
            const detail = document.querySelector('#details');
            if (!detail.open || !detail.textContent.includes('demo-01')) return 'detail';
            detail.close();
            document.querySelector('#reset').click();
            if (count() !== total) return 'reset';
          }
          document.querySelector('#account-primary').click();
          if (document.querySelector('#account-state').textContent !== '身份复核') return 'account';
          if (document.querySelectorAll('article').length !== 15) return 'metrics';
          if (document.body.innerText.split('离线看板不显示代理状态').length !== 3) return 'availability';
          return 'OK';
        })()
        """
        webView.evaluateJavaScript(script) { result, error in
            if let status = result as? String, status == "OK", error == nil {
                do { try ToolExport.check() } catch { print("FAIL: bundled offline tools"); exit(1) }
                print("PASS: bundled offline tools")
                self.adminWindow.show(testing: true)
                guard self.adminWindow.rows.isEmpty && !self.adminWindow.connected else { exit(1) }
                print("PASS: management window starts disconnected")
                guard self.proxyWindow.checkUI() else { print("FAIL: proxy window"); exit(1) }
                print("PASS: three proxy profiles, switch, remove and window cleanup")
                guard StatusView.checkUI() else { print("FAIL: native status view"); exit(1) }
                print("PASS: native status report")
                guard InventoryEditor.checkLocalUI() else { print("FAIL: native notes"); exit(1) }
                print("PASS: native notes UI with isolated fixture")
                print("PASS: WebKit dashboard, search, detail, reset, account demo, metrics, availability")
                exit(0)
            }
            print("FAIL: WebKit", result ?? "nil", error?.localizedDescription ?? "")
            exit(1)
        }
    }

    private func showError() {
        if testing { exit(3) }
        let alert = NSAlert()
        alert.messageText = "离线预览资源缺失或格式不符"
        alert.informativeText = "请重新生成本地预览并构建应用。"
        alert.runModal()
        NSApp.terminate(nil)
    }
}
