批次 R09 / report
状态 DONE
改动 仅新增 npc/monitor/main.go、npc/monitor/main_test.go
结果 前台监测客户端 monitor DIR：读取 server-ca.pem/device.pem/device.key/address.txt（仅回环或 RFC1918 私有 IPv4:端口，拒绝公网/DNS/URL/IPv6/非法端口），TLS1.3 双向证书验证、Proxy 显式 nil 禁代理、CheckRedirect 拒重定向，固定每 5 秒首条立即 POST https://地址/presence 仅 platform+architecture 两字段，只接受 204 且不读正文，单次超时 3 秒，Ctrl+C 正常停止，终端逐条显示成功/失败，无配置/控制/持久化/后台
测试 GOCACHE="$PWD/build/pi/report/cache" GOPROXY=off go test -count=1 ./npc/monitor，通过 7、失败 0；另冒烟用法与缺材料错误路径（不触网）
边界 TLS 握手、真实上报、204/重定向与 Ctrl+C 信号路径未单测（按卡不生成证书，留给协调者联调）
阻塞 无
日志 build/pi/report/test-r09.log
