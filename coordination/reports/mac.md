批次 R12I / mac
状态 DONE
改动 macos/ProxyList.swift（空列表起步、默认 cloudflare 模式、「代理 N」命名）、ProxyWindow.swift（移除本地演示模式与 EchoTunnel UI 选项、checkUI 空态起步适配）、AdminWindow.swift（详情卡全字段+空态、设备/本机代理双标签、侧栏「本机」分区入口、rows 差异刷新+选中/滚动/搜索保留+草稿保护）、Main.swift（本机入口接线）、tests/MultiProxyTests.swift（自行 add 三台）（Pi 交付；协调者修复 window-test 桩推进时序）
结果 ⌘P 与主窗口详情共享 ProxyList；5 秒刷新不再重置 UI；代理管理零演示数据
测试 sh macos/build.sh 0 错误；--smoke-test 7 PASS（新增「refresh keeps selection, protects draft and updates rows」）；proxy-check 20 PASS；local-acceptance 62 PASS
边界 真人视觉走查待所有者反馈；本机分区入口打开的是既有独立窗口（内容未重写进主窗口）
阻塞 无
日志 build/pi/mac、build/pi/R12I-acceptance.log
