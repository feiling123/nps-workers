# R12I / report · 文档同步与全仓核对

状态 DONE（仅文档，未改代码/脚本/测试）

## 改动
1. macos/README.md：主窗口开篇段落补四项交互（点击即显详情卡、设备/本机代理标签、本机分区四入口、5 秒差异无感刷新与草稿保护）；「⌘P 多 NPC 独立本机端口」改为「本机代理（⌘P 与主窗口标签页）」——启动空列表、「添加代理」、端口默认 1080 起按已运行数递增、无本地演示模式、与主窗口共享同一份列表（⌘P 完整视图）；冒烟描述改为空态与添加流程并含刷新草稿保护；云端用法的关闭语义改为按条目停止。
2. README.md：多 NPC 节删除「三条默认配置」与 NPC-A/B/C 预置表格，改为空列表+添加代理+1080 递增+主窗口标签共享；删除「演示模式在内存中回显…固定 -target」段（改为按流拨号、范围由 NPC 网络决定）；「成功连接固定后端」改为「按流拨号成功」；中继设备管理段改为主窗口（⌘D 聚焦）+差异刷新表述；macOS 应用节冒烟描述同步。
3. docs/operations.md §2：使用 bullet 扩为主窗口交互/刷新/代理三条（详情卡字段全列自 AdminSnapshot 现有字段、record_id 差异刷新、草稿与弹窗保护、断开才清空、空列表添加、共享列表）；删除陈旧「57 项 PASS」计数；§4 管理端行补「差异刷新下的选中保持与草稿保护」。

## 关键词核对（本地演示 / 演示链路 / NPC-A / 预置）
- 已清理：README.md（三条默认配置+NPC-A/B/C 表格、演示模式段、固定后端句）；macos/README.md（NPC-A/B/C 逐条选择段、默认 1080/1081/1082、「关闭窗口停止全部并清空」旧语义）；docs/operations.md（默认 1080/1081/1082、57 项计数）。
- 保留（测试桩/本地入口语义，非 App 行为声明）：README 与 macos/README 的 `make local-admin`「临时管理演示/离线演示设备」（本地合成桩入口）；README proxy-check 段「150 KB 回显/三端口分流」（测试覆盖描述）；docs/operations.md §1「预置（一次性）：npm ci」（依赖安装）；npc/relaydemo 文件头「演示运行器」（代码注释，指测试件，非本卡范围）。
- 归 mac 卡（本卡未改）：macos/tests/ProxyListTests.swift 的默认三条/NPC-A/.demo 断言与 ProxyList/EchoTunnel/checkUI/MultiProxyTests 改造（按卡自行 add 三台、去演示）。
- 未发现相关表述：docs/npc-build.md、docs/cloud-deploy.md、docs/admin-management.md、scripts/cloud-e2e.sh、device-selfcheck.sh、build-npc.sh。
- 历史记录保留：docs/verification-*.md、DEVELOPMENT_PLAN.md、coordination/ 的历史批次描述未逐行改动。

## 边界
- 未改 macos/ 代码与测试、cloud/、npc/、scripts/；未联网、未提交。
- 主窗口四项交互与冒烟/ window-test 新断言的实际行为以 mac/worker 卡落地为准，文档按契约描述。

测试 未执行（无命令权限；本批纯文档，验收随协调者 local-acceptance 进行）
日志 无
