# R02 本地验收通过

三份 Pi 报告见 [Mac](reports/mac.md)、[Worker](reports/worker.md)、[离线导出](reports/report.md)。状态以复测为准。

- macOS 的 46 项快照检查通过。按 reported_ms 比较，同一时间而接收时间或平台、架构不同时提示冲突。AppKit 实测本地报告导入、与自身比较、冲突、清空及错误处理。未手动操作文件选择器。
- Worker 13 项测试通过。审计和汇总只返回约定列，损坏结果整批拒绝。未连接云端。
- 协调者发现 Pi 的初版 --help 错误退出、嵌套 --id=-id=… 被接受。修复并加入回归，Go 报告包 10 项测试及 12 次独立 CLI 调用通过。
- make verify、make local-inventory、macOS 应用 --smoke-test --check-local-report 均通过。日志在 build/pi/R02。没有真实设备注册或在线判定。
