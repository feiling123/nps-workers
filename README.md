# nps-workers

首期 Agent 仅支持 macOS。Windows Agent 暂缓，NPC 候选平台不变。本机网络代理已经恢复开发并进入联调：入口仅在 macOS 本机（SOCKS5/HTTP，127.0.0.1），中转层用 Cloudflare（自建 relay-v1 + Durable Object）。管理版离线链路（签名清单、设备笔记、恢复包）不变。详见[代理中转实施计划](docs/proxy-relay-plan.md)。

桌面主窗口为真实管理端：连接中继后显示云端设备，支持新建、改名、轮换、删除与查看操作记录（审计）。未连接时仅显示连接面板（核对中继地址并输入管理密钥），不加载任何模拟数据或网页快照。⌘D 聚焦主窗口，⌘P 打开代理窗口。

## 多 NPC 端口与双 Mac 连接（R13B / R13C）

在 Mac 上按 **⌘P** 打开网络代理。三条默认配置可以同时启动。按 **⌘D** 管理设备，将每台 NPC 对应的设备密钥填入各自配置。名称方便识别，实际设备由密钥确定。

| 本机入口 | 配置名 | 示例网络 |
|---|---|---|
| `127.0.0.1:1080` | NPC-A | 家庭网络 |
| `127.0.0.1:1081` | NPC-B | 办公室网络 |
| `127.0.0.1:1082` | NPC-C | 其他自有网络 |

两台 Mac 可用同一个设备密钥同时连接同一 NPC，各自在本机选端口。关闭一台 Mac 的代理不影响另一台。每台 NPC 提供两个 Mac 连接名额，第三个连接收到 409。两台 Mac 仍共享设备授权，轮换密钥或删除设备会同时断开两台。并发管理的版本冲突处理见[设备管理](docs/admin-management.md)。

代理窗口仅监听本机回环。演示模式在内存中回显，中继模式仅连接 NPC 启动时指定的固定 `-target`。SOCKS5 与 HTTP CONNECT 请求中的不同目的地址都会指向同一服务，不能据此判断能访问整个设备网络。仅在已授权的测试环境使用，避免让实际应用把不同目的地的数据送到同一测试服务。

请同步更新 Worker、NPC 和 macOS 应用。先启动前台 NPC，再开启 Mac 代理。新版 Mac 需要中继确认 NPC 在线，收到 NPC 成功连接固定后端的确认后才向本机应用报告成功。停止 Mac 代理会断开本机连接，健康的前台 NPC 继续等待下一次连接。轮换、删除和 NPC 离开会断开中继。NPC 进程退出后需手动重启。

本机回归命令为 `GOPROXY=off make proxy-check`，依赖 macOS、Go、Node 和 cloud/deploy 的本地依赖。使用临时 Miniflare、合成凭证与回环服务，覆盖离线、取消启动、后端拒绝、再次连接、150 KB 回显、三端口分流、双客户端共享设备与撤销。完整 `make local-acceptance` 包含此检查。云端中继尚未验收。

## 同机设备监测

在已安装本地依赖和支持 `req -addext` 的 OpenSSL 的 Mac 上运行 `GOPROXY=off make local-presence`。程序在回环地址启动临时监测服务，两个独立的 Go 前台进程每 5 秒上报一次本机平台和架构。窗口每秒刷新，支持搜索、在线和离线筛选。两条记录都来自这台 Mac，不能据此判断跨机连接或云端设备的在线状态。关闭窗口或按 Ctrl+C 后清理子进程、临时证书和本地数据库。

自动检查用 `GOPROXY=off make presence-check`，需要本机回环端口和 AppKit。此入口独立于代理和离线清单。

macOS 应用可用 **⌘N** 打开本机设备笔记，按 **⌘S** 保存。支持加密备份和同机恢复。笔记独立于设备清单，恢复需要原钥匙串密钥。详见[操作说明](macos/README.md)与[第四轮验证](docs/verification-04.md)。

macOS 按 ⌘O 可打开设备状态报告窗口，导入 [本地 Worker 的只读报告](build/status-report.json)。这是一次性文件快照，不表示设备已注册或在线。见[第五轮验证](docs/verification-05.md)。

## 中继设备管理（R12C，本地验收）

**直接试用**　在已安装依赖的 Mac 上运行 `GOPROXY=off make local-admin`。程序会新建隔离的本地管理服务并自动打开窗口，显示一台离线演示设备。可以新建、改名、轮换和删除设备，所有变更只在这次演示中有效。关闭窗口会结束临时服务。无需 Cloudflare 账号。

打开 macOS 应用的“本机资料 → 中继设备管理…”（⌘D）。窗口显示编译时配置的中继地址。连接前请核对地址，输入该服务的管理员密钥。窗口每 5 秒刷新，可以按名称或设备 ID 查询、新建、改名、轮换密钥和删除。新密钥仅显示一次，轮换或删除会断开原设备的所有连接。关闭窗口会清除本次管理凭证。此窗口与同机前台监测和离线清单相互独立。

选择“操作记录”可查看最近 30 天内最多 50 条设备变更。若另一端先保存，当前操作会被拒绝，窗口会读取最新版本并提示核对。若换钥时网络中断，请先核对记录和设备版本，确认确实没收到新密钥后再轮换。R12C 客户端与 Worker 需要同步更新，旧客户端无法提交带版本的变更。

管理模式需要预先配置 Worker Secret `ADMIN_KEY`（32 至 128 个可见 ASCII 字符，不含空格，使用独立的随机值）。不要把它写进仓库、构建参数或安装包。服务端没有公开的初始化接口。未配置时管理接口关闭，仍保留旧版独立注册方式。启用管理模式后，旧注册入口返回 403，旧记录不会自动转入管理索引。两种模式的设备记录隔离，移除 Secret 会切回旧模式。

本地复测用 `GOPROXY=off make admin-check`。测试使用本机临时服务、合成凭证和独立的 Miniflare 数据库。它不会为已安装应用创建常驻服务。详见[接口和测试范围](docs/admin-management.md)。

## 一键部署中继到 Cloudflare（Deploy Button）

代码推送到 GitHub 后，用 Cloudflare 官方 Deploy Button 一键部署中继 Worker（浏览器内完成登录与部署，无需本机安装任何工具）。前置条件、命令行方式、`ADMIN_KEY` 启用与部署后验收见[云部署指南](docs/cloud-deploy.md)：

[![Deploy to Cloudflare](https://deploy.workers.cloudflare.com/button)](https://deploy.workers.cloudflare.com/?url=https://github.com/feiling123/nps-workers)

- 部署内容：`cloud/relay` 的 relay-v1 中继（DO 双端转发、HMAC 挑战应答、心跳 5 秒/15 秒空闲拆房）；配置在仓库根目录 `wrangler.jsonc`。
- **默认页面**可用 `vars.PAGE_HTML` 返回指定 HTML，或用 `vars.PAGE_TARGET` 转发到指定域名。转发时去除 Host、Authorization、Proxy-Authorization、Cookie 和 CF-Access-Jwt-Assertion，不跟随重定向。`/admin` 和 `/internal` 路径保留给管理功能，不能转给默认页面。两项留空将返回内置说明页。
- 命令行替代：`sh scripts/relay-deploy.sh`（自动引导登录、生成设备密钥并打印接入步骤；可带 `PAGE_TARGET=https://…` 或 `PAGE_HTML_FILE=页面.html`）。

以下为未配置管理员密钥时的旧版演示流程。启用管理模式后请从管理窗口创建设备，跳过旧版指纹注册。

1. 注册设备指纹（密钥的 SHA256 全 64 位十六进制）：
   `curl -X POST -H 'content-type: application/json' -d '{"fingerprint":"<指纹>"}' https://<中继域名>/register/<device_id>`
2. 设备端运行 npc：`npc-relay-demo -ws "wss://<中继域名>" -key <密钥>`
   流目标不再由 -target 固定：mac 端把 SOCKS5/HTTP CONNECT 解析出的目标编码进 OPEN 载荷，npc 按流拨号其可达网络。`-ws` 也接受完整 URL 形态：`https://` 等价 `wss://`、`ws://`/`http://` 仅回环，可带路径（如 `wss://<中继域名>/api/`，尾斜杠可选），路径须与服务端 `RELAY_PATH` 一致（默认 `/relay`）。
3. macOS 端：`RELAY_HOST=<中继域名> sh macos/build.sh`，打开“本机资料 → 网络代理…”（⌘P），粘贴设备密钥、注册指纹、启动代理。

云端验收：`sh scripts/cloud-e2e.sh <中继域名>`（构建测试件 → 注册 → npc → SOCKS5/HTTP 全链路含 150KB 跨帧；日志在 build/cloud-e2e/）。

适用范围：个人自用、仅本机入口、单用户。请自行确认 Cloudflare 服务条款对代理用途的适用性（见[网络访问评审](docs/network-access-review.md)）。

## 独立设备离线清单

使用 `GOPROXY=off make macos-preview` 构建应用。打开“本机资料 → 导出离线清单工具…”选择设备架构，在设备本机创建签名密钥并导出 JSON。按 ⌘N 进入设备清单，选择“导入签名清单…”并独立核对公钥指纹。可以按设备查阅历史、暂停导入、修改复查周期、撤销信任，也可导出带独立恢复码的 30 天恢复包。详见[使用和验收说明](docs/inventory-delivery.md)与[设备端命令](npc/inventory/README.md)。

## 本机前台采集

在安装好本项目本地依赖的 Mac 上，从仓库根目录运行以下命令。

```sh
GOPROXY=off make local-capture
```

应用会打开独立的采集窗口。Go 工具立即输出第一条本机资料，之后每秒一条，共四条。每次启动都使用新随机 ID。父进程把首条写入临时 D1，后续三条按采集时间更新。每次写入后，本地 Worker 按 ID 读回快照，父进程核对字段并通过匿名管道交给 AppKit 显示。结束后关闭窗口，临时数据库随程序释放。中途关闭窗口将中断采集。

登记和采集只对本机本次运行有效。没有设备身份认证、跨机连接或持久在线判定。Worker 仍是只读接口，写入只在本地测试进程发生。不会向云端发送设备数据。自动验收用 `GOPROXY=off make capture-check`，包含真实子进程、临时 D1、只读查询、隐藏窗口和异常输入。终端需要允许本机回环端口及 GUI 运行。

## 本地联调

在已准备好 Go、Python 3、Node.js、Xcode 命令行工具及本地 Worker 依赖的 Mac 上，从项目根目录执行 `GOPROXY=off make local-acceptance`。需要允许本机回环端口和 AppKit 窗口。命令依次构建预览、验证单份报告、运行批量测试并启动隐藏窗口自检。仅使用临时 D1 和合成数据。请勿在同一目录同时启动多次联调，避免覆盖生成中的文件。

如只需复查批量数据，运行 `GOPROXY=off make local-batch`。按 ⌘O 打开 `build/batch-before.json`，再选“对比另一份报告”并打开 `build/batch-after.json`。两份快照来自同一个虚构 ID，第二份上报时间晚 1 毫秒。30 个样本由同一台 Mac 生成，不能用来估算真实设备在线率或 Cloudflare 免费额度。

## 一键检查与发布入口

双击 [Cloudflare 管理端.command](Cloudflare%20管理端.command)，回车默认只运行本地检查。远程发布需要专用 D1、Access 配置、Wrangler 登录和终端确认。本轮未更改云端。见[部署说明](cloud/deploy/README.md)和[第六轮验证](docs/verification-06.md)。

## 本地启动（CLI 预览工具）

在仓库根目录运行 `make preview`，用浏览器打开 [build/dashboard.html](build/dashboard.html)。默认 5 台。调整规模时运行 `go run ./cmd/agent -devices 30 > build/dashboard.html`，支持 0（空清单，真实部署建议）、5、30。这是独立的命令行预览工具，与 macOS 应用无关：dashboard.html 只存在于 build/，不进入应用包。

运行 `make check` 检查格式、Go 静态分析、单元测试、内存 SQLite 迁移、预览构建和页面筛选逻辑。该命令将预览重生成为 30 台。测试不访问外部账户，每个数据库测试从新建内存库开始，结束自动释放。

验证环境为 macOS arm64、Go 1.27.2、Node 26.11.1、Python 3.15.2 及 make。Go 工具链版本见 go.mod。只读 Worker 的 jose 和 TypeScript 版本见 cloud/worker/package-lock.json。构建缓存默认放在 build 下。禁止提交真实配置、私钥、个人设备数据及构建产物。

## 目录与进度

- [cmd/agent](cmd/agent) 包含预览生成器和内嵌 HTML（仅 CLI 工具，与 App 无关）。[macos](macos) 包含管理端主窗口、离线清单与独立监测窗口。
- [internal/inventory](internal/inventory) 与 [internal/quota](internal/quota) 负责本地检索、统计周期、阈值和未知状态。
- [cloud/worker](cloud/worker) 记录环境规划。[迁移](cloud/migrations)和[测试](cloud/tests)覆盖管理元数据、审计、迁移与本地恢复。
- [shared](shared) 记录字段约定。[npc](npc) 包含离线清单、报告、前台监测与中继演示程序。
- [开发计划](DEVELOPMENT_PLAN.md) · [需求规格](REQUIREMENTS.md) · [技术设计](TECHNICAL_DESIGN.md) · [首次验证](docs/verification.md) · [第二轮验证和容量预测](docs/verification-02.md)
- [部署到 Cloudflare](docs/cloud-deploy.md) · [NPC 构建与设备端运行](docs/npc-build.md) · [实现与部署说明（一页式）](docs/operations.md)

## macOS 应用

在 macOS 上使用 Xcode Command Line Tools 运行 `make macos-preview`，打开 [NPS Management.app](build/NPS%20Management.app)。主窗口即管理端：未连接显示连接面板，连接后显示设备列表与详情。部署目标设为 macOS 13，当前已在 arm64 主机验证。开发签名仅供本机使用。应用不内嵌网页快照或合成设备数据。

首次检查只读 Worker 时在 cloud/worker 目录执行 `npm ci --ignore-scripts`，回到项目根目录执行 `make verify`。该命令执行整体检查并构建应用。额外运行 `"build/NPS Management.app/Contents/MacOS/NPSManagement" --smoke-test` 可在本机运行自检（离线工具、管理窗口未连接起始态与合成桩连接后的列表渲染、代理窗口三配置、状态报告与笔记 UI），自检结束自动退出。

- [用量快照格式](docs/usage-snapshot.md) · [容量报告](docs/capacity-report.md)
- [只读 Worker 与身份校验](cloud/worker/README.md) · [网络访问评审](docs/network-access-review.md)
- [第三轮验证](docs/verification-03.md) · [交付核对](docs/release-readiness.md)
