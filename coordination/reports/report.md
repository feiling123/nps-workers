批次 R12G / report
状态 DONE
改动 npc/relay/client.go（Event.Target）、npc/relaydemo/main.go（移除 -target，按流拨号 5s 超时、非法目标 RESET）、client_test.go、scripts/cloud-e2e.sh、device-selfcheck.sh、build-npc.sh、docs/npc-build.md、README（Pi 交付；协调者修 main_test dial 签名/事件补 Target、gofmt、proxy-check/multi-* 脚本去 -target）
结果 npc 无 -target，访问范围为其可达网络；五形态 URL+按流目标六平台全过（表已刷新 R12G 哈希）
测试 go test -race ./npc/... 全绿；device-selfcheck 用法 2/失败 1/存活 0；六平台编译 0 错
边界 真实设备、真实 DNS 目标解析未测
阻塞 无
日志 build/pi/report、build/pi/R12G
