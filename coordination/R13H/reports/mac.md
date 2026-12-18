批次 R13H / mac
状态 DONE
改动 npc/relay/client_test.go（仅测试）
结果 新增 TestClientServerCloseCode（Close 帧 4003+不可信文本：errors.As *CloseError、Code==4003、兼容 ErrOffline、文本含数字码且不回显自由文本）；增强空 Close（Code=0）、空闲（ErrIdle 兼容 ErrOffline）、认证拒绝（ErrDenied 兼容 ErrHandshake）、版本失败（ErrVersion 兼容 ErrHandshake）四项既有测试
测试 未执行（依赖协调者/worker 在 client.go 等落地 ErrIdle/ErrDenied/ErrVersion/*CloseError 后编译运行）
边界 仅断言哨兵与脱敏，未改生产代码与断线时机；EOF 原因未断言
阻塞 无
