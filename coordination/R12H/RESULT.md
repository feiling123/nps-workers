# R12H · 主窗口改造为 ChatGPT 风格真实管理端

2026-12-18，macOS arm64，Herdr nps-r02-dev 三位 zai/glm-5.3 Pi 交付，协调者集成、修复与提交。见 [Mac](reports/mac.md)、[Worker](reports/worker.md)、[Report](reports/report.md)。

## 动机

所有者反馈：主窗口仍显示「离线预览」与模拟数据，且未按此前要求参考 ChatGPT UI。根因：主窗口自项目初期即为烘入 app 包的 WKWebView 离线 HTML 快照，真实管理一直在 ⌘D 独立窗口；ChatGPT 风格当时只应用于 ⌘P 代理窗口。

## 结果

| 项目 | 说明 |
|---|---|
| 主窗口 | 原生 SwiftUI 三区布局（顶栏连接状态胶囊+中继地址+刷新/断开；260pt 侧栏：搜索+两行式设备行+新建设备；详情区：设备卡片+改名/轮换/删除+操作记录表），未连接时居中连接面板（密钥输入+错误提示） |
| 视觉 | 仅系统色与系统字阶、NSVisualEffectView 侧栏材质、深浅模式自动跟随、SF Symbols——HIG 遵循（apple-design 技能本机未安装，规范已蒸馏入任务卡） |
| 离线预览移除 | WKWebView 与 dashboard.html 嵌入彻底移出 App（CLI 预览工具保留）；⌘D=聚焦主窗口；⌘O/⌘N/⌘P 不变 |
| 冒烟 | 重写：未连接空态断言 + AdminHttpStub 桩连接渲染列表 + 其余原有检查；admin-client-check --window-test 双场景不回归 |
| 回归 | make proxy-check 20 PASS；make local-acceptance 61 PASS exit 0；构建 0 错误 |

## 协调者修复

① CLT 工具链无 SwiftUI 宏插件（`SwiftUIMacros.StateMacro` not found，最小复现确认）——`@State` 全部改为 model `@Published`（与全仓既有模式一致）；② `.background(.sidebar)` 在该 SDK 无此 ShapeStyle——改 `NSVisualEffectView` 桥接（材质自动跟随深浅）。

## 边界

布局未经真人视觉走查；所有者实际连接真实中继后的观感反馈留待下批微调。真实云端交互仍依赖部署验收。
