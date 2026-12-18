批次 R13D / mac
状态 DONE
改动 macos/RelaySocket.swift、macos/tests/RelaySocketLimitTests.swift（新建）
结果 新增 RelayReceiveBuffer 值类型（2 MiB 硬上限：恰满接受、超一字节即溢出清空并关闭、已关闭拒收、常规关闭保留未读积压沿用原排空语义）；RelaySocket 接收路径接入该积压，所有访问均在 lock 内，超限立即关闭、清空并唤醒读取端，已关闭后不再排队接收；传输、超时与连接建立行为未改，未触碰 RelayClient.swift。新增 @main 离线测试断言边界、拒绝与清空。
测试 未执行（由协调者统一执行；建议与 macos/RelaySocket.swift 合并编译运行）
边界 未覆盖真实 NWConnection 在线溢出时序与多线程并发读写（离线值类型测试）；溢出仅断开，不向调用方区分错误原因
阻塞 无
日志 无
