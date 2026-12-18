只修改 macos/RelayClient.swift、macos/ProxyWindow.swift、macos/tests/ 下测试。契约见 [BOARD.md](BOARD.md)。任务：

1. RelayClient：`openStream()` 改为 `openStream(target: ProxyHandshake.Target)`。编码规则按契约：host 含 `:`（IPv6）补方括号，域名转小写，`host:port` UTF-8 为 OPEN 载荷；编码后载荷为空视为失败不发流。ACK 等待与失败语义不变。保留一个无目标的内部入口仅供测试（或测试直接传 `.tcp(host:port:)`）。
2. ProxyWindow：真实中继模式的 `backend: { _ in relay.openStream() }` 改为把解析出的 target 传入；本机 EchoTunnel 演示后端不变。检查 ProxyLoopback 的 BackendFactory 调用路径无需改动即接通。
3. Swift 测试：新增 openStream 目标编码用例（IPv4、域名归一小写、IPv6 补括号、HTTP CONNECT 括号 IPv6 保持）；RelayEndToEndTests 的流建立改为带目标 `127.0.0.1:<echoPort>`（等 npc 侧完成后由协调者联调，先用本地桩验证载荷字节）。
4. macos/README.md「连接真实中继」与代理窗口说明补一句：⌘P 的 SOCKS5/HTTP CONNECT 目标按流转发给 npc 拨号，npc 可访问其所在网络。

纪律：`$VAR` 后跟全角标点必须 `${VAR}`（仅 sh）。不改 npc/、cloud/、scripts/。测试日志放 build/pi/mac。
