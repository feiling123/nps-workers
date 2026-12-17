只新增 docs/npc-build.md。不改 npc/ 源码（发现问题写 BLOCKED 上报）。任务：

1. 用合成密钥（64 位十六进制，例如 6f0000…递增序号，禁止真实密钥）对全部 6 个平台执行 `sh scripts/build-npc.sh <平台> wss://relay-demo.example.workers.dev <合成密钥>`：darwin-arm64、darwin-amd64、linux-amd64、linux-arm64、windows-amd64、windows-arm64。全部应为 CGO_ENABLED=0 纯静态交叉编译（GOPROXY=off）。
2. 记录每个产物的大小（字节）与 shasum -a 256 到 docs/npc-build.md 的表格，目录 build/npc/<平台>/npc[.exe]。
3. 阅读 npc/relaydemo/main.go，确认 injectedURL/injectedKey ldflags 注入、-ws/-wss/-key/-target 参数、零参数静默模式行为；将实际行为如实写入文档（不要照抄 scripts/build-npc.sh 注释）。
4. docs/npc-build.md 结构：六平台构建结果表 → 设备端运行（各平台一条命令、-target 覆盖默认 127.0.0.1:8080、ready 判定）→ 密钥安全说明（ldflags 注入的密钥存在于二进制内，设备被物理接触即视为泄露，建议轮换；也可运行时 -key 传入不落盘）→ 开机自启建议（launchd/systemd/任务计划程序各一句，不写完整配置）。不超过 100 行。

测试日志放 build/pi/report。
