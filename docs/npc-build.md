# NPC 六平台构建与设备端运行（R12D）

发布前本地准备记录：六平台交叉编译结果、设备端运行方式与密钥安全说明。
全程使用合成密钥与合成示例域名（契约示例 `www.test.com`），不含真实密钥、
账户名或仓库地址。构建由 `scripts/build-npc.sh` 完成：CGO_ENABLED=0、
GOPROXY=off、-trimpath、`-s -w`，并以 ldflags `-X main.injectedURL`、
`-X main.injectedKey` 注入中继地址与设备密钥。

## 一、六平台构建结果表

构建命令（密钥均为合成值 `6f…` 递增序号，非真实密钥；URL 为契约示例
`https://www.test.com/api/`，路径即中继 base path）：

```sh
sh scripts/build-npc.sh darwin-arm64  https://www.test.com/api/ 6f00000000000000000000000000000000000000000000000000000000000001
sh scripts/build-npc.sh darwin-amd64  https://www.test.com/api/ 6f00000000000000000000000000000000000000000000000000000000000002
sh scripts/build-npc.sh linux-amd64   https://www.test.com/api/ 6f00000000000000000000000000000000000000000000000000000000000003
sh scripts/build-npc.sh linux-arm64   https://www.test.com/api/ 6f00000000000000000000000000000000000000000000000000000000000004
sh scripts/build-npc.sh windows-amd64 https://www.test.com/api/ 6f00000000000000000000000000000000000000000000000000000000000005
sh scripts/build-npc.sh windows-arm64 https://www.test.com/api/ 6f00000000000000000000000000000000000000000000000000000000000006
```

URL 形态（`-ws` 与注入 URL 通用，与 macOS 端同一套规则）：
`wss://host[:port][/path/]` 与 `https://…` 等价（TLS，无端口默认 443）；
`ws://…` 与 `http://…` 等价（明文，无端口默认 80，仅本机回环联调）；
裸 `host:port` 行为不变（明文、无路径，回落默认 `/relay`）。URL 路径容忍
尾斜杠并去除；携带路径时取代默认 `/relay` 前缀，最终中继路径为
`路径 + /<device_id>/<side>`，须与服务端 `RELAY_PATH` 一致。路径自定义
只是防爆破混淆层，鉴权仍靠 HMAC 挑战应答与 ADMIN_KEY。

| 平台 | 产物 | 大小（字节） | SHA-256（shasum -a 256） |
|---|---|---|---|
| darwin-arm64 | build/npc/darwin-arm64/npc | 5251218 | 7cd1f0e64c0735667905b12f84af0effe6dfc32d9e067bd38da8f70d2fa41b5d |
| darwin-amd64 | build/npc/darwin-amd64/npc | 5735104 | 5eee3e613f91062feb357754273c0943bc8a1f6c9fc50592e2e05f3130abfc8b |
| linux-amd64 | build/npc/linux-amd64/npc | 5578912 | c146a6278913e0d46edcd727fce9bf078fc140f9e6b80c087683cd36941f7cff |
| linux-arm64 | build/npc/linux-arm64/npc | 5111968 | 6ff0b22581060e2fe15f44cc99c8672ecb427c2306ea31ce50b41283af06c620 |
| windows-amd64 | build/npc/windows-amd64/npc.exe | 5786112 | 427500b50d0bc255962ee9d2147a911d7690903b02a4536e28ec3bda77521ca9 |
| windows-arm64 | build/npc/windows-arm64/npc.exe | 5196800 | b4f78eef496ce58758c0f80162c7c1901de3ce0221fe1e7015f5359e333829c9 |

> 上表为 R12G 以 `https://relay-demo.example.workers.dev/api/`（完整 URL 带
> 自定义中继路径，OPEN 载荷按流目标）注入构建并实测的结果，密钥仍为合成
> 值。测试日志放 build/pi/report。

## 二、设备端运行（以 npc/relaydemo/main.go 实际行为为准）

各平台一条命令（注入版零参数即连中继；无 -target 参数）：

- macOS / Linux：`./npc`
- Windows：`npc.exe`

目标与访问范围（R12G 起按流提供）：

- 流目标地址来自对端 OPEN 帧载荷（`host:port` 文本）：npc 以
  `net.SplitHostPort` 解析，空载荷、解析失败或端口 0 打一行错误并回
  RESET；合法则按流拨号（5 秒超时），连接成功才回 ACK、失败回
  RESET，单流失败不影响其他流与进程。
- 访问范围是 npc 所在机器实际可达的任意网络（所有者决定，无目标白
  名单）；mac 端入口仍仅监听 127.0.0.1。

实际行为：

- 参数仅两个：`-ws`（中继地址，形态见第一节：裸 host:port、ws|http、
  wss|https 均可带路径；没有单独的 -wss 参数）、`-key`（设备密钥，
  64 位十六进制）。没有 -target 参数。
- 命令行优先：`-ws` 为空且注入值非空时回退到注入 URL，`-key` 同理；
  两者之一回退到注入值即进入静默模式。
- ready 判定：仅当 `-ws` 与 `-key` 均由命令行显式提供（完全未回退注入值）
  时，中继连接成功后向 stdout 打印一行 `ready`；零参数静默模式成功时不
  打印任何内容，失败时向 stderr 输出中文错误；每流成功不打印。
- 退出码：-key 非法（解码后不是 32 字节）→ 2；缺 -ws → 2；
  中继连接失败 → 1；中继事件流结束 → 0。十六进制密钥大小写均可解码。
- 连接路径为 `<base>/<由密钥派生的设备 ID>/npc`（base 默认 `/relay`，
  地址携带路径时取该路径）。

## 三、密钥安全说明

- ldflags 注入的密钥以明文存在于二进制内（`-s -w` 只去符号不加密），
  任何拿到二进制的人都能提取；设备一旦被物理接触即应视为密钥已泄露，
  建议立即轮换。
- 替代方式：构建时不注入密钥，运行时以 `-key` 传入（不编入二进制、
  不落盘）；注意显式传参时连接成功会打印 ready（见第二节）。
- 密钥格式：恰 64 位十六进制；build-npc.sh 构建侧只接受小写，运行时
  解码大小写均可。

## 四、开机自启建议（各一句，不写完整配置）

- macOS：用 launchd 添加一个指向 npc 二进制的 LaunchAgent，登录时启动。
- Linux：写 user 级 systemd 单元并 `systemctl --user enable`，配 Restart=always。
- Windows：在任务计划程序中创建“登录时运行”的任务，动作指向 npc.exe。

## 五、首次试运行（真实设备）

- 先用显式参数模式验证连通与鉴权（不先分发注入版）：
  `./npc -ws <中继地址> -key <设备密钥>`；或直接运行
  `sh scripts/device-selfcheck.sh <npc路径> <中继地址> <密钥64hex> [观察秒数=8]`。
  脚本在观察窗口内等待 ready 并校验进程存活：PASS 退出码 0（中继可达、
  鉴权通过），FAIL 退出码 1（附最后 5 行输出），参数错误 2；结束自动清理
  子进程。
- 通过后再分发注入版二进制（零参数静默模式，成功时无任何输出）。
- Windows 设备无该脚本：按同逻辑手动执行
  `npc.exe -ws <地址> -key <密钥>`，观察是否打印
  `ready` 且进程持续存活。
