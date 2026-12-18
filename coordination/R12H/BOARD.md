# R12H · 主窗口改造为 ChatGPT 风格真实管理端

上轮 [R12G](../R12G/RESULT.md) 收口。所有者反馈：主窗口仍显示"离线预览"与模拟数据，且布局未按此前要求参考 ChatGPT UI。原因：主窗口是项目初期的离线 HTML 快照（WKWebView），ChatGPT 风格只应用到了 ⌘P 代理窗口。本批次把主窗口替换为真实管理端。不联网、不部署、不提交 Git、只使用合成数据。

## 契约

- **主窗口 = 管理端**：复用 AdminClient/AdminSnapshot/AdminAudit（⌘D 现有引擎），SwiftUI 重做布局：左侧栏设备列表（名称、在线状态、撤销标记、搜索框），右侧详情/操作（改名、轮换、删除、If-Match 冲突提示）与操作记录（审计）；顶部显示中继地址（host+path）与连接状态；未连接时中央显示连接面板（管理密钥输入、错误提示）。
- **ChatGPT 风格**：卡片化、充分留白、系统深色模式自适应（NSAppearance 跟随）、无花哨配色（中性灰阶 + 单一强调色）、SF Symbols 图标、列表行高适中、圆角卡片阴影克制。
- **移除离线预览**：主窗口不再加载 WKWebView/dashboard.html；macos/build.sh 删除 dashboard 资源嵌入与相关断言（保留其余离线工具打包）；⌘D 菜单项改为聚焦主窗口（同一窗口）。⌘O 状态报告、⌘N 笔记、⌘P 代理窗口不变。
- **冒烟重写**：--smoke-test 移除 WebKit 断言，保留：ToolExport、管理窗口未连接起始态、代理窗口三配置、状态报告、笔记 UI；新增空列表→连接面板→合成桩连接→列表渲染的断言（复用 AdminHttpStub 思路，仅回环合成数据）。
- 不改 cloud/、npc/、cmd/。make check / make verify 的 CLI 产物断言不受影响（dashboard.html 仅存在于 build/，不再进 app 包）。

## 分工

- [nps-mac](mac.md) 主窗口 SwiftUI 重做 + build.sh/冒烟适配
- [nps-report](report.md) 文档：README/macos/README/operations 主窗口描述
- [nps-worker](worker.md) 验收链核对与 admin-management 一句说明

协调者负责集成、make local-acceptance、真实构建、git 提交。
