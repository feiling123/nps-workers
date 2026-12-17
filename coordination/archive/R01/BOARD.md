# R01 · 本地设备资料与只读报告一致性

当前已有本机资料导出、临时 D1 测试记录、管理员只读查询、macOS 文件导入。下面三项是本地验收准备，未实现真实注册、持续在线或自动状态同步。不得据此勾选上述验收项目。

| 角色 | 卡片 | 工作范围 | 初始状态 |
|---|---|---|---|
| mac | mac.md | macOS 本地报告解析与展示 | 待启动 |
| worker | worker.md | 只读查询与数据有效性 | 待启动 |
| report | report.md | 本地资料文件与格式测试 | 待启动 |

共享约定不变。设备标识为 32 位小写十六进制，平台 darwin、linux 或 windows，架构 arm64 或 amd64。报告使用 UTC 毫秒。上报时间不大于接收时间。原始观测四字段 device_id、platform、architecture、reported_ms。只读结果另含 observed_ms。未核验来源的本地记录不代表在线。任何变更先交协调者确认。

只有 Codex 改共享迁移、Makefile、cloud/local、计划、验收记录和任务卡。不操作云端、不创建远程控制或代理功能。
