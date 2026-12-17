# R02 · 本地资料核对与错误处理

R01 已收口。本批任务只处理用户主动打开的本地文件、只读管理服务和离线导出工具。严禁修改云端、添加联网客户端、代理、自动回连或执行指令。

| 角色 | 卡片 | 目标 | 状态 |
|---|---|---|---|
| mac | mac.md | 本机两份状态快照对比 | Herdr 执行中 |
| worker | worker.md | 审计与汇总响应字段校验 | Herdr 执行中 |
| report | report.md | 离线 CLI 参数及退出码测试 | Herdr 执行中 |

共享约定不变。原始报告为 device_id、platform、architecture、reported_ms。只读结果增加 observed_ms。32 位小写十六进制 ID。UTC 毫秒，0 < reported_ms ≤ observed_ms ≤ 当前时间。快照不证明设备在线。不要改变原有导出格式或放宽校验。仅协调者可改 Makefile、共享迁移、cloud/local、看板和进度。每个角色只写自己的报告，批次 R02。
