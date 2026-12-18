批次 R13A / report
状态 DONE
改动 npc/relay/client.go、npc/relay/stream.go、npc/relaydemo/main.go、npc/relay/client_test.go
结果 Config.ManualAck 开启手动确认（默认自动 ACK 兼容）+ Client.Accept 回 ACK；relaydemo 后端连成才确认、失败 ResetStream；streamTable 终态记录限 256 条 FIFO 淘汰（State 兼容）；终态/未知流迟到 DATA/CLOSE/RESET 静默丢弃防单流退出；pump 退出经 dropStream 清理 conns
测试 未执行（无命令权限；新增 TestClientManualAck、TestClientLateFramesTolerated、TestStreamTableTerminalHistory，请协调者跑 go test -race ./npc/... 与 e2e）
边界 未改固定 -target/无重连/驻留；迟到 ACK 仍按违规报错；淘汰后同 ID 重开视为新流
阻塞 无
日志 无
