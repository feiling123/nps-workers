批次 R13D / report
状态 DONE
改动 npc/relay/handshake.go、handshake_test.go、client_test.go（仅此三文件）
结果 落实 BUG-04：新增 handshakeProtocol="nps/2" 常量，challenge/response/welcome 三步均携带并校验 protocol 字段（缺失/错误/旧版本一律拒绝不降级，denied 允许无 protocol）；response 由 handshakeResponse 标出 nps/2，verifyResponse 同步要求版本；测试桩（testServer challenge/welcome、TestParseChallenge/HandshakeResponse/ParseVerdict）更新并新增 TestClientHandshakeProtocolVersion 四场景（challenge/welcome 缺失或旧版本 → ErrHandshake 且错误含“不兼容”）
测试 未执行（无命令权限；请协调者跑 go test -race ./npc/...）
边界 未改 HMAC 逻辑、未改 relaydemo/worker/mac 代码；worker 侧 incompatible denied 的生成与旧客户端互通由对应角色卡处理
阻塞 无
日志 无
