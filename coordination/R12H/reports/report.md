# R12H / report · 文档改写与全仓核对

状态 DONE（仅文档，未改任何代码/脚本）

## 改动文件
- README.md、macos/README.md、docs/operations.md、docs/inventory-delivery.md

## 各项处理
1. README 首段「当前桌面首页为离线管理预览…」→ 改写为：主窗口即真实管理端（连接后显示云端设备、增删改轮换与审计），未连接仅显示连接面板，⌘D 聚焦、⌘P 代理。
2. README「本地启动」→ 更名「本地启动（CLI 预览工具）」，保留 make preview/dashboard.html 说明并注明与 App 无关（dashboard.html 只存在于 build/，不进入应用包）。
3. macos/README 开篇 → 「# macOS 管理端应用」，主窗口布局一句话（侧栏设备列表 + 详情/操作/审计、顶部中继地址与连接状态、未连接中央连接面板）；删除 WKWebView/dashboard.html 快照段落与「先 make preview」前置；--smoke-test 描述改为新断言集（离线工具、管理未连接态与合成桩列表渲染、代理三配置、状态报告、笔记 UI，无 WebKit）。
4. docs/operations.md §2 → 删「make preview 必须先跑」与「-devices 0 空清单」两行，改为直接 RELAY_* 注入 + build.sh；§4 全量行去掉 WebKit（不再引用具体项数），新增管理端行（make admin-check，admin-client-check --window-test 不变）。
5. 其余关联清理：README「macOS 桌面预览」节改为「macOS 应用」（删打包合成设备/账户演示/WebKit 冒烟表述）、目录与进度「桌面预览」→「管理端主窗口」、「笔记独立于模拟清单」→「设备清单」；macos/README 云端用法与「中继设备管理」的 ⌘D 表述统一为主窗口（⌘D 聚焦）。

## 关键词核对（离线管理预览 / 离线预览 / dashboard.html）
- 已清理：README.md（首段、「本地启动」、「macOS 桌面预览」节、目录与进度行、笔记段）；macos/README.md（标题、开篇三段、「连接真实中继」首行）；docs/operations.md（§2 两行、§4 WebKit）；docs/inventory-delivery.md（首节「首页是内置演示…」句）。
- 保留（CLI 用途）：Makefile（preview / macos-preview 目标输出 build/dashboard.html）、cmd/agent（预览生成器）——CLI 产物说明按卡保留，dashboard.html 不再进 App 包。
- 归其他角色（本卡未改）：macos/Main.swift（WKWebView 加载 Bundle dashboard.html 与 WebKit 冒烟断言）、macos/build.sh（dashboard 资源嵌入与断言）——由 R12H mac 卡删除；make check/verify 的 CLI 断言不受影响。
- 历史记录保留：docs/release-readiness.md、DEVELOPMENT_PLAN.md、docs/verification-*.md 含旧表述，均自述适用范围（"仅适用于早期离线预览"等），非当前 App 行为声明，未逐行改动。
- 已确认无相关表述：docs/cloud-deploy.md（仅 Worker 落地页 PAGE_HTML）、docs/admin-management.md（worker 卡已更新为"桌面主窗口即管理端，⌘D 聚焦同一窗口"）。

## 边界
- 未改 cloud/、npc/、scripts/、cmd/、Makefile、macos/ 代码与构建脚本；未联网、未提交。
- 冒烟新断言、build.sh 行为与 make macos-preview 目标仍含 preview 依赖的细节以 mac 卡实际改动为准，文档按契约描述。

测试 未执行（无命令权限；本批为纯文档，验收由协调者随 mac/worker 改动统一进行）
日志 无
