只修改 docs/admin-management.md 与 cloud/relay/admin-client-check.mjs（仅当集成需要时小改，先读 mac 卡避免冲突；默认不动）。契约见 [BOARD.md](BOARD.md)。任务：

1. docs/admin-management.md「身份和权限」节补一句：桌面主窗口即管理端（⌘D 聚焦），连接后直接管理设备，无需单独演示窗口。
2. 核对 make check / make verify / make macos-preview / make local-acceptance 各目标在「App 不再嵌 dashboard.html」后的断言依赖：grep Makefile 中 build/dashboard.html、macos-preview、verify 链，确认仅 CLI 产物与 filter-test 依赖页面文件（不进 App 包），列出结论；发现必须改 Makefile 的耦合点写 BLOCKED 上报（不改 Makefile）。
3. cloud/relay/admin-client-check.mjs：确认 --window-test 驱动的 App 二进制路径与参数（--local-admin <port> [adminPath] --smoke-test）在新主窗口下语义不变；如 mac 卡的改动导致入口参数变化，仅允许同步 clientArgs 组装处，其余不动。

测试日志放 build/pi/worker。
