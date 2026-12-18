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
sh macos/build.sh  # 产物 build/NPS Management.app
```

- 应用使用临时签名，未公证。构建不读取 Worker 地址或密钥。
- 首次打开后按 ⌘, 设置服务地址与管理、中继路径，默认路径为 `/admin` 和 `/relay`。远程服务必须使用 HTTPS。启用自动连接后，管理员密钥存入本机登录钥匙串，下次启动自动登录管理端。关闭自动连接并保存可移除该密钥。
- 冒烟：`"build/NPS Management.app/Contents/MacOS/NPSManagement" --smoke-test`。
- 使用：主窗口（⌘D 聚焦）连接后管理设备；点击侧栏设备行即在右侧默认显示完整详情卡（名称、device_id、record_id、创建时间、版本、在线状态、NPC/Mac 双端在线、最近上报），详情区为「设备 / 本机代理」两个标签页。App 仅包含设备管理、本机代理与钥匙串，不再提供笔记、状态报告、本机采集、监测或离线清单功能。
- 刷新：设备列表每 5 秒按 record_id 差异更新，保留选中、滚动与搜索；正在编辑的名称草稿不会被刷新覆盖，弹窗或忙碌时跳过本轮；断开连接才清空列表。
- 代理：代理列表启动为空，点「添加代理」设置端口（默认 1080 起按已运行数递增）后启动；同一份列表由主窗口「本机代理」标签与 ⌘P 完整视图共享；停止后同端口可立即重启；撤销/换钥即断。
- 密钥免二次输入：管理端创建或轮换设备成功即把 64 位十六进制密钥写入本机钥匙串（键为 record_id），代理标签页选中设备时自动填充、可手动覆盖；删除设备同时移除对应钥匙串条目，轮换即替换，断开保留。窗口关闭只清内存凭证，重开自动回填。风险边界：钥匙串条目在同一登录会话内可被本机进程读取，介意者可轮换密钥使其作废。
- 可选认证：每条代理可单独配置用户名/密码（SOCKS5 走 RFC1929 子协商，HTTP CONNECT 校验 Basic Proxy-Authorization，失败分别断开或回 407）；留空为无鉴权，行为与原来完全一致；凭据仅存内存，随条目与窗口生命周期清空。
- 请求日志：代理详情下方实时显示最近 200 条请求（连接时间、目标 host:port、结果：建立/拒绝/认证失败），仅存内存，停止即清空，不落盘、不含请求载荷与凭据。
- 本地全量回归：`GOPROXY=off make local-acceptance`（含 proxy-check 多 NPC/双 Mac 联调）。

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
| 全量 | `GOPROXY=off make local-acceptance` | 格式/静态/单元/迁移/CLI 预览/管理端冒烟（不含 WebKit） |
| 管理端 | `GOPROXY=off make admin-check`（admin-client-check --window-test 不变） | 管理引擎、审计与主窗口复测（含差异刷新下的选中保持与草稿保护） |
| 代理链路 | `GOPROXY=off make proxy-check` | 握手 28 + 状态机 10 + 回环 22 + 生命周期 + OPEN 目标编码 + Miniflare+npc E2E（150KB 跨帧）+ 多 NPC 三端口 + 双 Mac 并发 |
| 中继单测 | `node --test cloud/relay/relay.test.mjs` | 38 项：双前缀路由、错误码、OPEN 载荷透传、多 Mac 流隔离、轮换断连 |
| Go NPC | `GOPROXY=off go test -race ./npc/...` | 五形态 URL 解析、EventOpen.Target、按流拨号 |
| 云端 E2E | `sh scripts/cloud-e2e.sh <域名> [前缀]` | 真实 Cloudflare（需先部署） |
| 设备自检 | `sh scripts/device-selfcheck.sh …` | 设备侧连通与鉴权预检 |

## 5. 常见问题

- **注册 403**：该部署已设 ADMIN_KEY，改用 ⌘D 管理窗口创建设备。
- **⌘D 401**：管理密钥错误；`503` = ADMIN_KEY 格式非法或房间状态不可用；`404` = 路径前缀不匹配（核对 ADMIN_PATH 与应用设置中的管理路径）。
- **代理无法建立**：`npc` 不在线（⌘D 看 sides）、前缀不一致、或 OPEN 目标在 NPC 网络不可达（本地先 `device-selfcheck`）。
- **重部署后路径失效**：Deploy Button 会重置 vars，改在 Dashboard 维护。
- **旧版混用**：R12G 起 OPEN 必带目标载荷，三端（Worker/Mac/NPC）须同批构建，旧 npc（-target 版）不能与新 Mac 端混用。

### NPC 断线与退出诊断（R13H）

NPC 在前台单次运行，断线后退出。终端只显示本地提示和数字状态码，不回显对端发来的原因文本、地址或路径。

- **EOF** 表示读取结束，NPC 没有收到 WebSocket 关闭通知。单凭它无法确认是否发生了部署。若收到的是空或截断的中继数据帧，终端会提示数据帧格式无效。
- **等待中继消息超时** 表示本机在规定时间内未收到任何入站消息，包括心跳。**4000** 表示中继主动报告空闲超时。
- **WebSocket 关闭码** 中，1000 表示正常关闭，1001 表示对端离开，1011 表示服务内部错误，1012 表示服务重启。若对端没有提供关闭码，终端会明确提示。
- **认证拒绝** 表示握手未通过，可能是设备密钥不符或设备已停用。4001 表示认证被拒，4002 表示协议错误，4003 表示设备授权已撤销或密钥已轮换。
- **协议版本不兼容** 表示握手未满足 `nps/2` 的版本要求。

## 6. 边界与未验证项

真实跨机（两台物理机经公网）、长期运行、吞吐实测、真实 Windows/Linux 设备运行均未验证；Cloudflare ToS 适用性未书面确认（见[评审](network-access-review.md)）。吞吐按 Mbps 级设计目标，不承诺大流量。本机代理为个人自用范围。
