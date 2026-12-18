# R13A · 本地故障修复
基线 58de995。仅本地合成数据和回环测试，禁止部署、联网、读取凭证、安装依赖、启动其他 Agent、git 提交或回退。仅改个人卡指定的文件和本批 reports/角色.md。不要执行共享 make 或写共享构建目录。协调者负责测试和集成。按 coordination/README.md 模板写不超过 8 行报告（批次 R13A，未执行测试写未执行），终端只给一行结论。
- [mac](mac.md) 管理启动、停止、意外断开。
- [worker](worker.md) 离线和断开语义。
- [report](report.md) 固定回环测试后端连接确认和资源回收。
- Codex 负责 RelayClient.swift、ProxyLoopback.swift、脚本、联调与文档。
共用契约保持现有固定 -target，不新增目标转发、后台服务或自动重连。Worker 给 mac 的 welcome 增加 npcOnline 布尔值。mac 端发现 false 即拒绝启动。Worker 对无有效对端的 OPEN 返回 RESET。NPC 必须在固定后端连接成功后才回复 ACK，失败回 RESET。Mac 端收到 ACK 才报连接成功。Mac 主动退出关闭所有流，健康前台 NPC 等待下次连接。撤销和轮换仍断开两侧。
