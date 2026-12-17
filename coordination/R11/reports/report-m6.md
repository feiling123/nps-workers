批次 R11 / report（M6 客户端 TLS）
状态 DONE
改动 仅 npc/relay/ 内：ws.go（resolveAddress/tlsClient、wsDial 增 tlsConf 参数）、client.go（Dial 委派新入口 DialWithTLS）、ws_test.go、client_test.go（服务器构造支持 TLS 监听、客户端提前断开不再误报）、新增 ws_tls_test.go
结果 API：Dial 签名不变并识别地址前缀——"wss://" 走 TLS（crypto/tls.Client 包装，ServerName=主机名、InsecureSkipVerify=false、MinVersion TLS1.2、无端口默认 443），"ws://" 明文（默认 80），裸 host:port 明文；新入口 DialWithTLS(ctx, address, path, key, cfg, *tls.Config) 供测试注入 RootCAs，nil 即生产严格默认，明文既有路径与测试不受影响
测试 GOCACHE="$PWD/build/pi/report/cache" GOPROXY=off go test -count=1 ./npc/relay，通过 39、失败 0；go test -race -count=2 通过；TLS 测试用 x509+ECDSA P-256 自签 CA（IP SAN 127.0.0.1）自建 TLS WS 服务器，覆盖 wss 升级+挑战应答+帧收发、未知 CA 拒绝、默认严格拒绝自签证书、ws:// 前缀仍明文
边界 未与真实 Cloudflare edge 联调（M6 云端实测待协调者）；未覆盖客户端证书 mTLS 与证书轮换；npc/relaydemo（mac 角色文件）未改动，其调用方改传 wss:// 前缀地址即可复用新能力
阻塞 无
日志 build/pi/report/test-r11-m6.log、build/pi/report/test-r11-m6-race.log
