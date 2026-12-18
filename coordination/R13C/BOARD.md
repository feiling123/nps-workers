# R13C · 多 Mac 并发
用户明确要求两台 Mac 可同时使用同一台 NPC。仅针对已有固定服务，多台已授权 Mac 各自独立。禁止增加动态目的地、常驻、重连或改变鉴权。仅 read/edit/write 本地工具，不读凭据、无网络/部署/安装/git 操作。保留工作区 R13A/B 全部未提交内容，仅写本角色卡指定文件与本批 reports/角色.md。报告格式见 coordination/README.md，测试由协调者执行。
同房间 1 NPC + 2 Mac，已满返回 409。各自独立握手，welcome 保留 npcOnline 和 firstStreamID。Mac 的流编号独立，同号请求必须正确隔离；NPC 看到不重复的全局流号，ACK/DATA/CLOSE/RESET 仅返回对应 Mac 并恢复原号。单 Mac 关闭、认证失败、超时均不得干扰另一 Mac 或 NPC。NPC 掉线、撤销、换钥均清理所有 Mac。sides.mac 仍为任意存活 Mac 的布尔值。旧单 Mac 验收保持，只有旧「第二个 Mac 必须 409」断言应改为「第三个 Mac 必须 409」。现有单 Mac 按序场景（流号 7、11、12 等）保留原号。
