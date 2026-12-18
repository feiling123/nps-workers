批次 R13A / worker
状态 DONE
改动 cloud/relay/room.mjs、cloud/relay/relay.test.mjs
结果 mac welcome 增加 npcOnline（alive=已认证未死未超窗）；OPEN 对无/未认证/超窗对端回 RESET 且不建流；已认证 Mac 断开改为清流并向 NPC 逐流发 RESET、保留健康 NPC 与心跳等待下次连接；NPC 离开仍拆房、撤销/轮换仍立即双侧 4003；身份验证未改
测试 未执行（协调者运行 node --test cloud/relay/relay.test.mjs；原 data waits 用例已改写覆盖 RESET，另补 npcOnline true/false 与 Mac 断开保留 NPC 共 2 个新用例，原 35 项回归未削弱）
边界 过期（超窗）对端 OPEN→RESET 未单独计时用例（与未认证同代码路径）；未覆盖真实 Go/mac 客户端行为
阻塞 无
日志 无
