# R12K · 本机离线功能全删（所有者决定）

上轮 [R12J](R12J/BOARD.md) 活动中（mac 卡在写）。所有者确认全删以下 App 功能：设备笔记（⌘N 及备份/恢复/恢复包）、状态报告（⌘O）、本机采集、监测窗口、离线清单工具及其打包。App 聚焦：设备管理（主窗口）+ 本机代理 + 钥匙串。**并发纪律**：本批 worker/report 卡先行（与 R12J-mac 无文件交集：Makefile/scripts/cloud-local/docs）；mac 卡（Swift 删除与 build.sh/冒烟）待 R12J-mac 交付后由协调者派发。不联网、不提交 Git。

## 删除范围

- App 内：设备笔记/状态报告/本机采集/监测/离线清单工具的窗口与菜单入口、离线工具打包（ToolExport）、冒烟相关断言。
- 保留：RelayConfig、代理链路、管理端、钥匙串（SecItem 封装抽为独立文件保留）。
- CLI 侧：cmd/agent 预览生成器保留（CLI 工具与 App 解耦）；关联 make 目标与 scripts 一并清理或保留按卡片分工。

## 分工

- [nps-worker](worker.md) Makefile/scripts/cloud-local 目标清理（先行）
- [nps-report](report.md) 文档清理（先行）
- [nps-mac](mac.md) Swift 删除 + build.sh + 冒烟（协调者待 R12J 收口后派发）

协调者负责集成、全链回归、提交。
