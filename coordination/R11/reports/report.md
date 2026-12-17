批次 R11 / report
状态 DONE
改动 仅新增 npc/relay/（frame/handshake/stream/ws/client 五个源文件与对应测试）
结果 M4 客户端核心：relay-v1 帧编解码（7 字节头、payload≤65535、单标志与心跳帧约束）、流表 OPEN/CLOSE/DATA/RESET/HEARTBEAT/ACK 状态机（对端 OPEN 自动回 ACK、链路断开即全流 RESET）、HMAC-SHA256 挑战应答材料（device_id=SHA256(密钥)前 32 位小写十六进制）、最小 RFC6455 客户端（升级握手校验 101/Accept、客户端掩码、三档长度、Ping 自动 Pong、拒收掩码服务器帧），默认心跳 5 秒、15 秒无活动判离线
测试 GOCACHE="$PWD/build/pi/report/cache" GOPROXY=off go test -count=1 ./npc/relay，通过 32、失败 0；go test -race -count=2 亦通过；测试内自建回环 WS 服务器覆盖分帧边界、心跳、断流（静默超时与 Close）与握手失败
边界 仅明文 ws 回环；WSS/TLS、真实 Worker/DO 联调、吞吐、Ctrl+C 信号路径未覆盖（M5/M6）；对端 OPEN 回 ACK 的语义为草案内定义，需协调者与 M3 服务端对齐
阻塞 无
日志 build/pi/report/test-r11.log、build/pi/report/test-r11-race.log
