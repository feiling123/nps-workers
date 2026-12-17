# R03 · 30 份离线报告的本地集成验收

只用虚构 ID、本地文件、临时 Miniflare D1 和已有只读 Worker。禁止云端、外部请求、真实身份、线上设备、回连、代理和远程执行。只处理本卡，不修改其他角色文件。不要把模拟样本称为在线设备或性能实测。协调者负责 Makefile 和联调。本轮每个角色的报告批次为 R03。

| 角色 | 任务 | 状态 |
|---|---|---|
| mac | Swift 验证前后两批快照 | 已分配 |
| worker | 本地 D1 批量回归 | 已分配 |
| report | 生成本地测试输入 | 已分配 |

统一契约：从项目根目录执行。build/batch-input.json 是恰好 30 个四字段原始报告的 JSON 数组。ID 是整数 1 至 30 各自格式化为 32 位小写十六进制，顺序递增，reported_ms 来自实际离线命令。build/batch-output.json 是同序 30 个对象的数组，每个对象只有 before、after，分别为同一 ID 的五字段只读快照。before.reported_ms 比原始值少 1 毫秒，after.reported_ms 等于原始值，observed_ms 均为本轮本地参考时间。平台架构不变。全部为合成测试样本。
