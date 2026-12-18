# nps-workers 实现与部署说明

一页式操作手册：从源码到可用代理链路。所有命令在仓库根目录执行，标注了各自的适用环境与验证状态。配套文档：[架构与协议](proxy-relay-plan.md) · [管理模式](admin-management.md) · [部署细节](cloud-deploy.md) · [NPC 构建](npc-build.md) · [推送前清单](github-push-checklist.md)。

## 0. 总览

```
本机 App（SOCKS5/HTTP 127.0.0.1）
   │  WSS（TLS），OPEN 帧按流携带目标 host:port
   ▼
Cloudflare Worker（relay-v1：RelayRoom/DeviceIndex DO，HMAC 挑战应答）
   │  WSS
   ▼
NPC（Go，六平台交叉编译）──按流拨号──▶ NPC 所在网络的任意目标
```

- **入口只在本机回环**（127.0.0.1），系统全局代理不受影响。
- **访问范围 = NPC 机器可达的网络**（R06 语义）：SOCKS5/HTTP CONNECT 的目标地址按流编码转发，NPC 按流拨号，无固定 `-target`。
- **鉴权**：管理端 `ADMIN_KEY`（Bearer）+ 中继 HMAC 挑战应答；`ADMIN_PATH`/`RELAY_PATH` 路径自定义仅是防扫描混淆层。
- 前提依赖：macOS arm64 + Xcode CLT、Go 1.27+、Node 24+（`cloud/deploy`、`cloud/worker` 各自 `npm ci`）、Python 3。全程 `GOPROXY=off` 可离线。

## 1. Cloudflare 部署（中继）

**方式 A · Deploy Button（推荐，无需本机工具）**

1. 推送仓库到**公共** GitHub 仓库（先核对 [推送清单](github-push-checklist.md)，替换 README 内两处 `<你的用户名>`）。
2. 打开 `https://deploy.workers.cloudflare.com/?url=https://github.com/<你的用户名>/nps-workers`，登录并部署。部署内容 = 根 `wrangler.jsonc`（`cloud/relay/index.mjs`，DO 绑定 RELAY/INDEX，迁移 v1/v2）。
3. 记录 `nps-relay.<子域>.workers.dev`。

**方式 B · 命令行**

```sh
# 预置（一次性）：cd cloud/deploy && npm ci
ADMIN_PATH=/$(openssl rand -hex 4) RELAY_PATH=/$(openssl rand -hex 4) \
  sh scripts/relay-deploy.sh          # 浏览器登录后部署，打印域名与前缀
# 可选页面定制：PAGE_TARGET=https://… 或 PAGE_HTML_FILE=页面.html
```

**启用管理模式（可选但推荐）**

```sh
KEY=$(openssl rand -hex 32)           # 32–128 可见 ASCII、无空格；离线保存
cloud/deploy/node_modules/.bin/wrangler secret put ADMIN_KEY \
  --config cloud/relay/wrangler.jsonc   # 仓库根目录执行
```

- 未设 `ADMIN_KEY`：管理接口 404，旧版指纹注册（`POST /register/<id>`）可用。
- 已设：设备一律经管理窗口（⌘D）创建，旧注册 403。
- 路径变量（`ADMIN_PATH`/`RELAY_PATH`）建议 Dashboard → Settings → Variables 维护——重新 Deploy Button 会把 vars 重置为空。
- ToS 提示：仅个人自用、单用户；适用性见[网络访问评审](network-access-review.md)。

**部署后验收**

```sh
sh scripts/cloud-e2e.sh <域名> [中继路径前缀]   # 默认 /relay；未设 ADMIN_KEY 时全自动
# 全链路：注册 → npc(WSS) → SOCKS5/HTTP 150KB 跨帧；日志 build/cloud-e2e/
# 已设 ADMIN_KEY：用 ⌘D 建设备后手验，或 device-selfcheck（见 §3）
```

## 2. macOS 管理端编译

```sh
make preview                       # 生成内置页面（必须先跑）
go run ./cmd/agent -devices 0 > build/dashboard.html   # 可选：空清单，不携带合成设备
RELAY_ADMIN_URL=https://<域名>/<管理前缀>/ \
RELAY_WS_URL=wss://<域名>/<中继前缀>/ \
  sh macos/build.sh                # 产物 build/NPS Management.app
# 未自定义路径时：RELAY_HOST=<域名> sh macos/build.sh（admin=/admin、ws=/relay）
```

- 编译期严格校验（域名/端口/路径/TLS：非回环强制 TLS），产物为本地临时签名（本机可用，未公证）。
- 冒烟：`"build/NPS Management.app/Contents/MacOS/NPSManagement" --smoke-test`。
- 使用：⌘D 管理窗口（输入 ADMIN_KEY，创建/轮换/删除设备，密钥仅显示一次）；⌘P 代理窗口（多设备列表，默认 1080/1081/1082 端口，粘贴设备密钥启动；撤销/换钥即断）。
- 本地全量回归：`GOPROXY=off make local-acceptance`（57 项 PASS，含 proxy-check 多 NPC/双 Mac 联调）。

## 3. NPC 设备端编译与部署

```sh
sh scripts/build-npc.sh <平台> https://<域名>/<中继前缀>/ <设备密钥64hex>
# 平台：darwin-arm64/amd64、linux-amd64/arm64、windows-amd64/arm64
# 产物 build/npc/<平台>/npc[.exe]（CGO_ENABLED=0 纯静态，5–6MB，无 -target 参数）
```

设备上运行（零参数静默；也可显式传参便于观察 ready）：

```sh
./npc -target 127.0.0.1:8080        # ✗ 已无此参数
./npc                               # ✓ 注入版静默连接；连接后按流拨号
./npc -ws wss://<域名>/<前缀>/ -key <hex>   # 显式模式，打印 ready
```

- **目标地址来自代理流量本身**（SOCKS5/HTTP CONNECT 解析），NPC 拨号 5 秒超时，失败该流 RESET。
- URL 形态：`https://`≡`wss://`、`http://`≡`ws://`（仅回环联调）、裸 `host:port`（明文默认路径）；路径须与服务端 `RELAY_PATH` 一致。
- 首次部署自检（macOS/Linux 设备）：`sh scripts/device-selfcheck.sh <npc路径> wss://<域名>/<前缀>/ <密钥> 8`——ready 且进程存活即 PASS。
- 产物大小与 SHA-256 见 [NPC 构建文档](npc-build.md)；密钥经 ldflags 注入存在二进制内，设备失窃视为泄露，轮换即可作废。

## 4. 完整验证矩阵（本地已全部通过）

| 检查 | 命令 | 覆盖 |
|---|---|---|
| 全量 | `GOPROXY=off make local-acceptance` | 57 项 PASS：格式/静态/单元/迁移/预览/管理/采集/监测/清单/恢复/WebKit |
| 代理链路 | `GOPROXY=off make proxy-check` | 握手 28 + 状态机 10 + 回环 22 + 生命周期 + OPEN 目标编码 + Miniflare+npc E2E（150KB 跨帧）+ 多 NPC 三端口 + 双 Mac 并发 |
| 中继单测 | `node --test cloud/relay/relay.test.mjs` | 38 项：双前缀路由、错误码、OPEN 载荷透传、多 Mac 流隔离、轮换断连 |
| Go NPC | `GOPROXY=off go test -race ./npc/...` | 五形态 URL 解析、EventOpen.Target、按流拨号 |
| 云端 E2E | `sh scripts/cloud-e2e.sh <域名> [前缀]` | 真实 Cloudflare（需先部署） |
| 设备自检 | `sh scripts/device-selfcheck.sh …` | 设备侧连通与鉴权预检 |

## 5. 常见问题

- **注册 403**：该部署已设 ADMIN_KEY，改用 ⌘D 管理窗口创建设备。
- **⌘D 401**：管理密钥错误；`503` = ADMIN_KEY 格式非法或房间状态不可用；`404` = 路径前缀不匹配（核对 ADMIN_PATH 与 RELAY_ADMIN_URL）。
- **代理无法建立**：`npc` 不在线（⌘D 看 sides）、前缀不一致、或 OPEN 目标在 NPC 网络不可达（本地先 `device-selfcheck`）。
- **重部署后路径失效**：Deploy Button 会重置 vars，改在 Dashboard 维护。
- **旧版混用**：R12G 起 OPEN 必带目标载荷，三端（Worker/Mac/NPC）须同批构建，旧 npc（-target 版）不能与新 Mac 端混用。

## 6. 边界与未验证项

真实跨机（两台物理机经公网）、长期运行、吞吐实测、真实 Windows/Linux 设备运行均未验证；Cloudflare ToS 适用性未书面确认（见[评审](network-access-review.md)）。吞吐按 Mbps 级设计目标，不承诺大流量。本机代理为个人自用范围。
