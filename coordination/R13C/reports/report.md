批次 R13C / report
状态 DONE
改动 cloud/relay/relay.test.mjs（仅测试）
结果 旧占用断言改为「第三个 Mac 409」（前两台先各自完成握手）；新增三测试：双 Mac 认证后同号流隔离（NPC 全局流号不重复、DATA/ACK/CLOSE/RESET 恢复原号且不串线）、单 Mac 断开仅复位自身 + 重连后迟到响应被拒且全局流号不复用、托管轮换同时关闭 NPC 与两台 Mac（4003、record_id 稳定）
测试 未执行（无命令权限；协调者跑 node --test cloud/relay/relay.test.mjs）
边界 未改生产代码；映射关系经数据标记发现、不依赖顺序；firstStreamID 仅断言存在且为正整数；NPC 主动掉线清理双 Mac 归 worker 卡
阻塞 无
日志 无
