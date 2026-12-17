只修改 scripts/cloud-e2e.sh（仅限构建与参数段）、macos/README.md。任务：

1. 复核协调者新移入的 scripts/cloud-e2e.sh：构建段（GOPROXY=off go build ./npc/relaydemo；swiftc 文件清单 ProxyHandshake/ProxySession/ProxyLoopback/RelayClient/RelaySocket/tests/RelayEndToEndTests.swift）、调用参数（host 443 tls=1 echoPort key device）须与 macos/tests/RelayEndToEndTests.swift 的参数定义一致；HOST 校验拒绝回环。发现问题直接修正脚本。
2. 实际执行 `sh scripts/cloud-e2e.sh relay-demo.example.invalid`：应在构建成功后于注册步骤失败（DNS/连接错误），确认 0/3、1/3 两步日志出现在 build/cloud-e2e/。禁止连接任何真实域名。
3. macos/README.md 新增「连接真实中继」一节：`make preview` 后 `RELAY_HOST=<workers.dev 域名> sh macos/build.sh`（非回环自动 TLS）；⌘D 管理窗口需 ADMIN_KEY、⌘P 代理窗口粘贴设备密钥的云端用法；RELAY_HOST 仅接受 DNS/IPv4/localhost/::1 的约束。不超过 20 行。
4. 跑 `make preview && sh macos/build.sh`（默认回环），确认 bundle 生成且 `--smoke-test` 退出码 0。

测试日志放 build/pi/mac。不改其他文件；不改 npc/ 与 cloud/ 源码。
