批次 R11 / mac（M5 端到端与 UI）
状态 DONE
改动 新增 macos/RelayClient.swift、macos/ProxyWindow.swift、macos/tests/RelayEndToEndTests.swift、npc/relaydemo/main.go、build/pi/mac/relay-server.mjs、build/pi/mac/run-e2e.sh；修改 macos/ProxyLoopback.swift（TunnelConnection 抽象）、macos/Main.swift（菜单入口）、macos/build.sh（编译清单）、docs/proxy-relay-plan.md
结果 M5 全链路打通：SOCKS5/HTTP 客户端 → 本机入口 → Swift 中继客户端（RFC6455 掩码 WS + JSON HMAC 握手 + relay-v1 帧）→ Miniflare RelayRoom → npc relaydemo（Go）→ 回环 echo，150KB 跨帧往返；ChatGPT 风格代理管理窗口接入应用（关闭即停止，演示后端为内存回显，真实中继留 M6）
测试 E2E 三进程联跑 3 次全过（每次 6 项检查）；单测复跑 session 10 + loopback 10 全过；M3 6 项、M4 34 项回归通过；应用 18 文件 swiftc -typecheck 通过
边界 UI 的中继真实接入（设备密钥管理/中继配置）与真实 curl 实机演示未做；吞吐与并发未压测；M6 需用户解除云禁令并确认 ToS 风险
阻塞 无（M5 期间修复两处自身缺陷：WS 掩码位缺失、流读信号量错配；握手协议已由 report 角色对齐 M3 JSON 形态）
日志 build/pi/R11/e2e.log、build/pi/R11/verify-m5.log、build/pi/mac/R11-proxy-session.log、build/pi/mac/R11-proxy-loopback.log
