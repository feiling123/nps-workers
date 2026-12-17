# R12D · GitHub 发布与部署交付准备

2026-12-17，macOS arm64，Herdr nps-r02-dev 三位 zai/glm-5.3 Pi 交付，协调者（Codex）集成、验证与提交。见 [Mac](reports/mac.md)、[Worker](reports/worker.md)、[Report](reports/report.md)。

| 项目 | 本地结果 |
|---|---|
| git 基线 | 318 文件首次提交（9948230），敏感扫描通过（仅合成示例值） |
| 云端 E2E 脚本 | scripts/cloud-e2e.sh 移入仓库（自构建 npc+Swift 测试件）；无效域名演练：构建过、注册按预期 DNS 失败退出 6 |
| NPC 六平台 | darwin-arm64/amd64、linux-amd64/arm64、windows-amd64/arm64 全部编译成功（CGO_ENABLED=0，5.1–5.8MB），大小与 SHA-256 已登记 docs/npc-build.md |
| macOS 构建 | 默认回环与 RELAY_HOST 云端注入（TLS=true）两种构建均通过 --smoke-test |
| 部署文档 | docs/cloud-deploy.md：Deploy Button、命令行、ADMIN_KEY、验收步骤；与 index.mjs 交叉核对 8 条文档差异待补 |
| 修复的缺陷 | ① npc 无 -wss 标志：README/cloud-e2e.sh 的 -wss 调用会直接报错，已改 -ws；② -target 必填无默认值：build-npc.sh「零参数运行」注释错误，已更正；③ build-npc.sh 尾部 echo 的全角括号变量名 bug（$EXT（ 解析为未定义变量，脚本退出码 1 但产物已生成），已用 ${EXT} 修复；④ wrangler secret put --config 路径不一致，已统一为仓库根相对路径 |

**边界**　仍无真实云端部署、无跨机验证、无真实设备运行。docs/cloud-deploy.md 中命令未实际执行（按卡不联网），首次部署由所有者执行。Pi 本轮无命令执行权限，构建与测试由协调者串行代跑。

**后续**　①所有者推送 GitHub → Deploy Button 部署 → sh scripts/cloud-e2e.sh 验收；②8 条 admin-management.md 文档差异补录；③真实 ADMIN_KEY 设置后用 ⌘D 管理窗口复测管理链路；④NPC 产物在真实 Windows/Linux 设备试运行。
