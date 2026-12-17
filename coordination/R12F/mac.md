只修改 macos/build.sh、macos/ 下客户端源码与 tests/。契约见 [BOARD.md](BOARD.md)。任务：

1. macos/build.sh：新增可选 `RELAY_ADMIN_URL`（https:// 或回环 http://）与 `RELAY_WS_URL`（wss:// 或回环 ws://）。解析 scheme/host/port/path（复用现有 host、port 校验规则；path 按契约格式校验、容忍并去除尾斜杠；非回环禁止明文 scheme）。二者可单独设置：设置者覆盖派生值，未设置者继续由 RELAY_HOST/RELAY_PORT/RELAY_TLS 派生默认路径（admin=/admin、ws=/relay）。生成的 RelayConfig.swift 扩展为 adminHost/adminPort/adminTLS/adminPath 与 wsHost/wsPort/wsTLS/wsPath 八字段。校验失败在写任何文件前退出。更新脚本头部注释与用法示例。
2. AdminClient.swift：端点 URL 由（scheme,host,port,path）四元组构造：`<scheme>://<host>[:port]<path>/devices…`。构造入口接受这组参数（保持现有调用兼容默认 /admin）。AdminWindow 状态栏显示当前管理 host+path。ProxyWindow/RelayClient/RelaySocket：WSS 路径改为 `<path>/<device_id>/mac`（默认 /relay 行为不变）。
3. Swift 测试：AdminClientTests 增加 URL 构造用例（自定义 path 的列表/轮换 URL、默认派生、尾斜杠归一）；RelayClient 相关现有测试补一例自定义 path 的请求路径断言（若结构允许，用本地明文中继桩）。
4. macos/README.md「连接真实中继」节补 RELAY_ADMIN_URL/RELAY_WS_URL 两行说明与示例。

纪律：sh 脚本中 `$VAR` 后跟全角标点必须写 `${VAR}`（本仓已三踩此坑）。不改 npc/、cloud/、scripts/。测试日志放 build/pi/mac。
