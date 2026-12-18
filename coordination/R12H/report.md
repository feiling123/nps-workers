只修改 docs/ 与 README.md。契约见 [BOARD.md](BOARD.md)。任务：

1. README.md：首段「当前桌面首页为离线管理预览…首页不连接 Cloudflare」整段改写为：桌面主窗口为真实管理端（连接中继后显示云端设备、支持增删改轮换与审计），未连接时仅显示连接面板；「本地启动」一节保留 CLI 预览工具说明但注明与 App 无关（dashboard.html 不再进应用包）。
2. macos/README.md：开篇改为「主窗口即管理端」（布局一句话：侧栏设备列表+详情与操作记录）；删除或改写「WKWebView 仅读取应用包内置 dashboard.html 快照」等过时段落；--smoke-test 描述同步（无 WebKit 项）。
3. docs/operations.md §2：macOS 编译一节删去「make preview 必须先跑」与「-devices 0 空清单」（App 不再嵌页面），改为直接 RELAY_* 注入 + build.sh；§4 验证矩阵同步（冒烟不含 WebKit；admin-client-check --window-test 不变）。
4. 全仓 grep「离线管理预览\|离线预览\|dashboard.html」核对：cmd/agent 与 Makefile 的 CLI 用途说明保留；凡声称"App 内嵌/加载 dashboard"的表述必须清理。列一份核对结果到报告（文件+行+处理）。
5. 不改 cloud/、npc/、scripts/（cloud-e2e.sh 的 Swift 构建清单不动——RelayEndToEndTests 独立于 App 包）。

测试日志放 build/pi/report。
