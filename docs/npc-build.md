# NPC 六平台构建与设备端运行（R12D）

发布前本地准备记录：六平台交叉编译结果、设备端运行方式与密钥安全说明。
全程使用合成密钥与示例域名 `relay-demo.example.workers.dev`，不含真实密钥、
账户名或仓库地址。构建由 `scripts/build-npc.sh` 完成：CGO_ENABLED=0、
GOPROXY=off、-trimpath、`-s -w`，并以 ldflags `-X main.injectedURL`、
`-X main.injectedKey` 注入中继地址与设备密钥。

## 一、六平台构建结果表

构建命令（密钥均为合成值 `6f…` 递增序号，非真实密钥）：

```sh
sh scripts/build-npc.sh darwin-arm64  wss://relay-demo.example.workers.dev 6f00000000000000000000000000000000000000000000000000000000000001
sh scripts/build-npc.sh darwin-amd64  wss://relay-demo.example.workers.dev 6f00000000000000000000000000000000000000000000000000000000000002
sh scripts/build-npc.sh linux-amd64   wss://relay-demo.example.workers.dev 6f00000000000000000000000000000000000000000000000000000000000003
sh scripts/build-npc.sh linux-arm64   wss://relay-demo.example.workers.dev 6f00000000000000000000000000000000000000000000000000000000000004
sh scripts/build-npc.sh windows-amd64 wss://relay-demo.example.workers.dev 6f00000000000000000000000000000000000000000000000000000000000005
sh scripts/build-npc.sh windows-arm64 wss://relay-demo.example.workers.dev 6f00000000000000000000000000000000000000000000000000000000000006
```

| 平台 | 产物 | 大小（字节） | SHA-256（shasum -a 256） |
|---|---|---|---|
| darwin-arm64 | build/npc/darwin-arm64/npc | 5250882 | 53c9f2dc27e6c5af1296b49ad76a4218004ddf9d487fbd6f565af40aae51926c |
| darwin-amd64 | build/npc/darwin-amd64/npc | 5718416 | 94b22b12f7e389208fbbe334ced8ca5a777335ba4f3f639fac5f6ca7b4500f04 |
| linux-amd64 | build/npc/linux-amd64/npc | 5566624 | d9578871896b8da1c108a24407619e40ba1775f3e2105305b653ed6f0df25f45 |
| linux-arm64 | build/npc/linux-arm64/npc | 5111968 | 230d55a24105f07dd9099e695a1f0d99a84c258287e3ca6ac56ab912435c4eda |
| windows-amd64 | build/npc/windows-amd64/npc.exe | 5771776 | 9dfaff326570e865e307288b1f8cc181403f7e893eae928a9d4a07a271d8c082 |
| windows-arm64 | build/npc/windows-arm64/npc.exe | 5185536 | e3f0897cc85d8edd0c4b9e83d4e64b515345b193058e4e8d519bbeedb29e0237 |

> 本轮 Pi 无命令执行权限，未实际运行构建：上表大小与哈希由协调者执行
> 上述六条命令后填写（字节取自产物文件，哈希取自 `shasum -a 256`），
> 测试日志放 build/pi/report。

## 二、设备端运行（以 npc/relaydemo/main.go 实际行为为准）

各平台一条命令（注入版零参数即连中继，-target 指定本地假后端）：

- macOS / Linux：`./npc -target 127.0.0.1:8080`
- Windows：`npc.exe -target 127.0.0.1:8080`

实际行为（与 scripts/build-npc.sh 注释的差异如实标注）：

- 参数仅三个：`-ws`（中继地址，host:port 或 wss://host；没有单独的 -wss
  参数）、`-key`（设备密钥，64 位十六进制）、`-target`（本地假后端
  host:port）。
- 命令行优先：`-ws` 为空且注入值非空时回退到注入 URL，`-key` 同理；
  两者之一回退到注入值即进入静默模式。
- 【与脚本注释不符】`-target` 在代码中没有默认值：未提供时直接报
  “参数错误：需要 -ws 与 -target（或编译期注入 URL）”并以退出码 2 结束；
  脚本注释里的“默认 127.0.0.1:8080”并不存在，运行必须显式携带 -target。
- ready 判定：仅当 `-ws` 与 `-key` 均由命令行显式提供（完全未回退注入值）
  时，中继连接成功后向 stdout 打印一行 `ready`；零参数静默模式成功时不
  打印任何内容，失败时向 stderr 输出中文错误。
- 退出码：-key 非法（解码后不是 32 字节）→ 2；缺 -ws 或 -target → 2；
  中继连接失败 → 1；中继事件流结束 → 0。十六进制密钥大小写均可解码。
- 连接路径为 `/relay/<由密钥派生的设备 ID>/npc`；收到 OPEN 流后向
  `-target` 拨号（5 秒超时）并双向转发；演示场景仅面向本机回环假后端。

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
  `./npc -ws <中继地址> -key <设备密钥> -target 127.0.0.1:9`；或直接运行
  `sh scripts/device-selfcheck.sh <npc路径> <中继地址> <密钥64hex> [观察秒数=8]`。
  脚本在观察窗口内等待 ready 并校验进程存活：PASS 退出码 0（中继可达、
  鉴权通过），FAIL 退出码 1（附最后 5 行输出），参数错误 2；结束自动清理
  子进程。
- 通过后再分发注入版二进制（零参数静默模式，成功时无任何输出）。
- Windows 设备无该脚本：按同逻辑手动执行
  `npc.exe -ws <地址> -key <密钥> -target 127.0.0.1:9`，观察是否打印
  `ready` 且进程持续存活。
