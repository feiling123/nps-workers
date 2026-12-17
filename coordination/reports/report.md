批次 R12F / report
状态 DONE
改动 npc/relay/ws.go（resolveAddress 四返回值+URL 路径解析、IPv6 双括号修复）、ws_test.go 契约用例、scripts/cloud-e2e.sh 第二参数、RelayEndToEndTests relayPath 参数与路径探针、文档（Pi 交付；协调者修 ws_tls_test 旧用例、删重名测试、RelayPathProbe 两处指针/init 编译错）
结果 npc 接受 wss/https/ws/http/裸 host:port 五形态，路径尾斜杠归一；URL 带路径时请求 = base+/<device>/<side>
测试 go test -race ./npc/... 全绿；本地三进程隧道 E2E（ws://127.0.0.1:port/tunnel/ + 旧 /relay 404）通过；cloud-e2e 带路径参数构建过、DNS 失败按预期；六平台以 /api/ URL 重编全过并刷新产物表
边界 裸 host:port 带路径未定义（按契约拒绝于拨号层）；真实设备运行未测
阻塞 无
日志 build/pi/report/、build/pi/R12F/
