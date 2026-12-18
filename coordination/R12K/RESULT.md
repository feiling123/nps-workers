# R12K · 本机离线功能全删（所有者决定）

2026-12-18，所有者确认「全删」。R12K 与 R12J 并行（worker/report 先行，mac 卡待 R12J-mac 收口后接力，文件无交集）。提交 b286374 + 后续协调者收口提交。

## 结果

- **App 内移除**：设备笔记（⌘N 及加密备份/恢复/30 天恢复包）、状态报告（⌘O）、本机采集、监测窗口、离线清单工具及 OfflineTools 打包——15 个 Swift 源文件与 9 个测试文件 `git rm`；SecItem 封装保留为 KeychainStore.swift（R12J 依赖）。
- **构建链**：build.sh 编译清单与打包段同步；冒烟缩为核心 5 项（主窗口空态/桩连接/刷新保护/钥匙串/代理三配置）。
- **Makefile**：local-batch、capture-*、presence-*、inventory-*、snapshot-check、local-inventory 等目标删除；local-acceptance 新链 = verify + admin-check + window/proxy 检查（27 项 PASS）。
- **脚本/服务**：cloud/local presence/capture/monitor/batch 演示服务与对应 Python/Node 用例清空；scripts 中仅被保留目标引用的留下（release-inventory.py 及其测试一并移除）。
- **文档**：README/macos/README/operations 同步；App 定位收敛为：设备管理（主窗口）+ 本机代理 + 钥匙串。
- cmd/agent CLI 预览生成器保留（与 App 解耦）。

## 验证

make check、make verify 相关断言链不变（CLI 侧）；构建 0 错误；冒烟 5 PASS；local-acceptance 新链 27 PASS exit 0；proxy-check 20 PASS。

## 边界

DEVELOPMENT_PLAN 中 P1-08（笔记/恢复）等历史验收项随功能删除而失效，工作记录按本批注明；二进制体积与构建时长下降（少编 24 个文件）。
