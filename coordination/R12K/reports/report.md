# R12K / report · 文档清理（本机离线功能全删）

状态 DONE（仅文档：README.md、docs/operations.md、macos/README.md，未改任何代码/脚本）

## 删除与改写
1. README.md：首段「管理版离线链路（签名清单、设备笔记、恢复包）不变」→ 已按所有者决定移除、App 聚焦设备管理/本机代理/钥匙串；删除「同机设备监测」整节（含 local-presence/presence-check）、⌘N 笔记段、⌘O 状态报告段、「独立设备离线清单」节（含恢复包表述）、「本机前台采集」节（含 capture-check）；「本地联调」删 local-batch/⌘O 批量段并重写为管理端+代理链路+共享检查；「目录与进度」压缩为两句（CLI 工具链一句＋macos 聚焦一句）；macOS 应用节冒烟句去掉离线工具/状态报告/笔记断言；部署演示第 3 步删「本机资料」菜单路径与注册指纹表述。
2. docs/operations.md：§2 使用 bullet 删「本机」分区子句，加「App 仅包含设备管理、本机代理与钥匙串」声明；§4 全量行删「采集/监测/清单/恢复」（保留 check/verify/admin-check/proxy-check/local-acceptance/cloud-e2e 各行）；文件内无其他「本机资料」表述。
3. macos/README.md：开篇删「本机」分区子句并加聚焦声明；「构建脚本…离线工具打包」→ 删离线工具打包；冒烟描述删离线工具/状态报告/笔记断言；整节删除「本地监测窗口」「设备状态报告」（含 --check-local-report/--check-batch-pair 自检标志段）「本机设备笔记」＋「导出与恢复」（含 test-store 段）。保留：主窗口、连接真实中继、本机代理、版本与关闭提示、中继设备管理各节。

## 关键词核对（笔记 / 状态报告 / 采集 / 监测 / 离线清单 / 恢复包）
- 已清理：上列三个文件（详见各条）。
- 不改（按卡）：coordination/ 历史记录；DEVELOPMENT_PLAN.md（协调者收口统一更新工作记录）。
- 超范围待协调者决定：docs/inventory-delivery.md 与 npc/inventory/README.md 描述 CLI/设备端离线清单工具（CLI 侧保留），但其中 ⌘N 导入签名清单等 App 入口表述已与删除后的 App 不符，不在本卡三文件内，建议收口时删除或归档；docs/verification-04/05.md 为历史验证记录（README 链接已随段落删除，文件保留）。
- 保留（CLI/历史/评审文档）：README「本地启动（CLI 预览工具）」与 make check/verify 描述、docs/usage-snapshot.md、docs/capacity-report.md、docs/proxy-relay-plan.md、docs/release-readiness.md、cloud/worker 相关文档；README 中保留的「本机资料 → 中继设备管理…」菜单提法对应未删除的管理功能。

## 边界
- 未改 Makefile/scripts/cloud-local（worker 卡先行）、未改 macos/ 代码（R12K-mac 待派发）、未联网、未提交。
- Swift 删除、build.sh 与冒烟实际落地后如与文档细节有出入，以 mac 卡为准再校正。

测试 未执行（无命令权限；本批纯文档，验收随协调者全链回归进行）
日志 无
