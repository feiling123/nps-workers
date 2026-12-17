批次 R11 / report（握手适配）
状态 DONE
改动 npc/relay/handshake.go、npc/relay/client.go（仅 handshake 方法）、npc/relay/handshake_test.go、npc/relay/client_test.go（模拟服务器握手段）
结果 客户端握手层对齐 cloud/relay/room.mjs 的 JSON 文本协议：TEXT {"type":"challenge"} → 客户端回 TEXT {"type":"response","response":Base64(HMAC-SHA256(密钥材料,挑战))}（密钥材料=SHA256(设备密钥)全 32 字节即注册指纹，device_id 不上传）→ TEXT welcome/denied（welcome 的 role 字段忽略），通过后链路仅二进制 relay-v1 帧；帧层与 Dial/Open/Send/CloseStream/ResetStream/Read/Close 签名均未改动
测试 GOCACHE="$PWD/build/pi/report/cache" GOPROXY=off go test -count=1 ./npc/relay，通过 34、失败 0；go test -race -count=2 通过；另以 Python 标准库交叉核对 HMAC 链与 room.mjs WebCrypto 语义一致
边界 未与真实 room.mjs/Miniflare 做进程间联调（M5 协调者负责）；welcome 附带 role 等扩展字段仅忽略未校验
阻塞 无
日志 build/pi/report/test-r11-adapt.log、build/pi/report/test-r11-adapt-race.log
