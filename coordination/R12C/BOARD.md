# R12C 管理操作审计与并发保护
三位 Pi 只写卡片指定文件，不读无关文件、凭据、真实配置、其他会话，不联网、不部署、不执行命令。测试和集成由协调者负责，终端仅一行报告。
GET /admin/audit 的响应恰为 {"now_ms":19000,"events":[{"at_ms":18000,"actor":"owner","action":"rename","record_id":"11111111111111111111111111111111","result":"success"}]}。最近 30 天（含边界），最多 50 项，时间非递增且均为正的 JS 安全整数。record_id 固定 32 位小写 hex，actor 固定 owner，action 取 create/rename/rotate/delete，result 取 success/stale/disabled。禁止记录设备名、密钥或请求正文。
