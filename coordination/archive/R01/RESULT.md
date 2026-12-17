# R01 收口 · 2026-12-17

三份任务已复核，验收范围为本地只读报告链路。原始交接见 [mac](reports/mac.md)、[worker](reports/worker.md)、[report](reports/report.md)。

- macOS 状态快照与中文错误说明通过 34 项检查。AppKit 实际导入本地 Worker 结果、状态显示及清除自检通过。
- Worker 通过 7 项测试。修正交接口径：多余数据库列被白名单投影剔除，合规数据仍返回 200。无效数据、未来时间或返回 ID 与请求不一致时返回 404。各条损坏数据测试先恢复并验证正常基线。
- NPC 本地报告包通过 6 项测试，仍仅导出四个字段。没有联网、注册或在线判定。

协调者按顺序完成 make verify、make local-inventory、macOS --smoke-test --check-local-report。覆盖 5 个 Go 包、30 项 Python、7 项 Worker、11 项部署、3 项账户演示及 Swift 检查。完整验证日志在本机 build/pi/R01/verify.log。未部署、未接触真实云端。未新增完整通过的主计划验收项。
