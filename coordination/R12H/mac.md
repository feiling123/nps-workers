只修改 macos/AdminWindow.swift（重构为 ChatGPT 风格主窗口）、macos/Main.swift（主窗口替换 WKWebView、菜单调整）、macos/build.sh（移除 dashboard 嵌入）。契约见 [BOARD.md](BOARD.md)。任务：

1. 布局（参考 macOS 系统应用 Mail/Notes 与 ChatGPT 桌面端的三区结构，全部系统控件）：
   - 窗口 1000×640 起、可缩放；标题「NPS 管理」。
   - **顶栏**：左侧连接状态胶囊（在线=强调色圆点+文字；离线=灰）；右侧中继地址（host+path，secondary 字号 11）、刷新按钮、连接/断开按钮。
   -**左侧栏 260pt**：顶部搜索框（Filter 设备名/ID）；设备行两行式（首行名称 semibold 13，次行「状态 · v版本」secondary 11；已撤销置灰+「已停用」标签）；底部「新建设备」按钮。
   - **右详情区**：选中设备卡片（名称可编辑、device_id/record_id/创建时间/版本/在线状态字段表）；操作按钮组（改名/轮换密钥/删除，删除与轮换需确认弹窗——沿用现有逻辑）；下方「操作记录」审计表。
   - **未连接态**：居中空态（SF Symbol "antenna.radiowaves.left.and.right" 64pt secondary）、中继地址展示、管理密钥 SecureField、连接按钮、错误文案区。
2. 视觉规范（HIG 遵循）：只用系统色（controlAccentColor/secondaryLabelColor/systemBackground 等，禁止硬编码 RGB）；侧栏标准材质（NSVisualEffectView sidebar 材质或 SwiftUI 对应）；深浅模式全自动跟随（不写 if dark）；16pt 外边距、8pt 卡片内距、列表行 padding 上下 6pt；按钮统一系统样式（无自定义描边花活）；排版仅用系统字阶（title/body/footnote）。
3. 逻辑复用：AdminClient/AdminSnapshot/AdminAudit/冲突/If-Match/审计引擎**原样保留**，只换视图层与窗口组织；⌘D 菜单项改为「显示管理窗口」聚焦主窗口；⌘O/⌘N/⌘P 不变。
4. macos/Main.swift：删除 WKWebView 及 dashboard 加载（browser 属性、decidePolicyFor、didFinish 冒烟段）；应用启动即展示管理主窗口。
5. macos/build.sh：删除 `test -s build/dashboard.html`、dashboard 拷贝与 cmp 断言；离线工具打包、RelayConfig 注入、签名链不动。
6. --smoke-test 重写：移除 WebKit 断言；保留 ToolExport、管理窗口未连接起始态、代理三配置、状态报告、笔记 UI；新增空态断言（未连接面板可见、列表为空）。
7. 兼容：`node cloud/relay/admin-client-check.mjs --window-test`（--local-admin 流程）改完后必须仍通过——startDemo/show(testing:) 入口语义保持。

纪律：不改 cloud/、npc/、cmd/。测试日志放 build/pi/mac。
