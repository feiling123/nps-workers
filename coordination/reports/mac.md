批次 R12G / mac
状态 DONE
改动 macos/RelayClient.swift（openStream(target:) 目标编码：IPv6 补括号、域名小写、host:port 载荷）、macos/ProxyWindow.swift（backend 传 target）、tests/RelayEndToEndTests.swift（RelayOpenStub 载荷断言 + E2E 带目标）（Pi 交付；协调者修探针三处编译错、重排 MultiProxyTests 后端传参）
结果 OPEN 帧携带归一目标；proxy-check 含「relay open target encoding and payload bytes」PASS；多代理与双 Mac 联调恢复
测试 make proxy-check 全绿；local-acceptance 57 项 PASS
边界 真实网络目标（DNS 解析在 npc 侧）未实测
阻塞 无
日志 build/pi/mac、build/pi/R12G/acceptance.log
