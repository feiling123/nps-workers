批次 R13C / worker
状态 DONE
改动 cloud/relay/room.mjs
结果 sides 改为 npc/mac1/mac2 槽位（两 Mac 满后第三台 409，/relay/…/mac 自动入空槽）；mac welcome 保留 npcOnline 与各自 firstStreamID（role 仍为 'mac'）；Mac 本地流号经 Math.max(nextStreamID, 本地号) 映射为唯一 NPC 全局号并查 UInt32 上限（超限回 RESET 不建流），NPC 侧 ACK/DATA/CLOSE/RESET 仅发所属 Mac 并恢复其本地号，Mac 只能经自身 Map 访问自己的流；单 Mac 断开/认证失败/空闲超时仅清理自身流并保留 NPC 与另一 Mac，NPC 离线及撤销/换钥仍 teardown 清全部映射（NPC 收全局号、各 Mac 收本地号）；sides.mac 为任一存活 Mac 的布尔；鉴权未动
测试 未执行（协调者运行 node --test cloud/relay/relay.test.mjs；按卡不改测试）
边界 旧「第二个 Mac 必须 409」断言将按看板由他人改为「第三个 Mac 409」；双 Mac 同号隔离等新用例由他人编写；单 Mac 场景（7、11、12 等原号）经映射恒等保持
阻塞 无
日志 无
