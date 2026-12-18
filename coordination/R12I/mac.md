只修改 macos/ 下文件（AdminWindow.swift、Main.swift、ProxyList.swift、ProxyWindow.swift、tests/ 下相关测试）。契约见 [BOARD.md](BOARD.md)。任务按优先级：

1. **代理管理去演示**：ProxyList.init() 不再预置 3 台（空列表+空态引导）；add() 默认 mode=.cloudflare、默认名「代理 N」（serial 续号）；删除「本地演示」ProxyMode UI 选项与 mode=.demo 分支（EchoTunnel 及 demo 模式仅当测试需要时保留，否则一并删除）；ProxyWindow.checkUI 改为：空列表起步 → add() 三次 → 断言端口 1080/1081/1082 与选中/移除/密钥清理逻辑不变。macos/tests/MultiProxyTests.swift 的 `items.count == 3` 前置改为循环 add() 三台。
2. **详情默认展示**：点击侧栏设备行即选中并显示完整信息卡：名称、device_id、record_id、创建时间（UTC 毫秒格式化）、版本、在线状态、NPC/Mac 双端在线、最近上报时间。全部字段来自 AdminSnapshot.Device 现有解析。无选中显示「从左侧选择设备」空态。
3. **详情双标签**：「设备 / 本机代理」Tab。代理页：端口输入（默认 1080+已运行数递增）、设备密钥 SecureField、启动/停止、运行状态与错误。与 ⌘P 窗口共享同一 ProxyList 实例（通过 Main 注入或单例化，端口/设备冲突提示沿用）；⌘P 保留完整列表视图。
4. **本机资料归拢**：侧栏下半「本机」分区：设备笔记、状态报告、本机采集、离线清单工具四入口，点击打开对应现有窗口（不重写内容）；菜单快捷键全保留。
5. **无感刷新**：rows 差异更新（按 record_id 对齐，List 稳定 id）；保留 selection/滚动/搜索；草稿保护（draftName 非空且 ≠ 当前名时 syncDraft 不同步；仅 selection 变化或草稿为空时同步）；dialogOpen 或 busy 跳过本轮定时刷新；断开连接才清空。
6. **冒烟扩展**：checkUI/新断言：空列表起步；二次列表响应（合成桩）后 selection 保持、草稿未被覆盖。

纪律：CLT 无 SwiftUI 宏插件——**禁止 @State/@Observable 宏**，状态一律 model @Published（R12H 已踩坑）；sh 内 `$VAR` 后跟全角标点必须 `${VAR}`。测试日志放 build/pi/mac。
