# R12F · 自定义管理路径与中继路径（防爆破）

上轮 [R12E](../R12E/RESULT.md) 本地收口。所有者决定：默认 `/admin` 是扫描器必扫路径，管理 URI 与中继 URI 均须部署时可自定义；客户端在编译期注入完整 URL。本批次改服务端路由、客户端 URL 解析与编译注入。不联网、不部署、不提交 Git、只使用合成数据与示例域名（www.test.com 为契约示例）。

## 接口契约（三端必须严格一致）

**路径格式**：`^/[A-Za-z0-9_-]{1,32}(/[A-Za-z0-9_-]{1,32}){0,3}$`，无尾斜杠，总长 ≤ 64。客户端解析 URL 时容忍尾斜杠并去除。

**服务端环境变量**（wrangler vars，非 secret，空串=未设置用默认）：
- `ADMIN_PATH`（默认 `/admin`）：管理族路由前缀。设置后 `ADMIN_PATH/devices`、`ADMIN_PATH/audit`、`ADMIN_PATH/devices/{id}`、`ADMIN_PATH/devices/{id}/rotate` 生效，旧 `/admin` 族一律 404。
- `RELAY_PATH`（默认 `/relay`）：中继族路由前缀。设置后 `RELAY_PATH/<device_id>/{mac,npc}` 生效，旧 `/relay` 族一律 404。`/register`、`/internal` 不变。
- 非法值（格式错、与另一路径相同/互为前缀、撞 `/`、`/register`、`/internal`）：该族新旧前缀路由全部 503（fail closed，与 ADMIN_KEY 格式错误同语义）。
- 自定义前缀精确匹配（区分大小写）；前缀后须为 `/` 或结尾（`/adminpathx` 不匹配 `/adminpath`）。

**客户端 URL 形态**（npc 与 macOS 同一套解析规则）：
- `wss://host[:port][/path/]`、`https://host[:port][/path/]`（≡wss）
- `ws://host[:port][/path/]`、`http://host[:port][/path/]`（≡ws，仅允许回环目标）
- 裸 `host[:port]`：明文、无路径（→ 默认 `/relay`）
- macOS 管理端点 = URL + `devices` 等（URL 含路径 `/adminpath/` 时即 `…/adminpath/devices`）；中继 WS 路径 = 路径 + `/<device_id>/<side>`。

**macOS 编译注入**（macos/build.sh，均可选、向后兼容 RELAY_HOST）：
- `RELAY_ADMIN_URL=https://www.test.com/adminpath/`（⌘D 管理窗口）
- `RELAY_WS_URL=wss://www.test.com/api/`（⌘P 代理窗口及 mac 侧中继连接）
- 未设置时沿用 RELAY_HOST 派生：admin=`{scheme}://host[:port]/admin`、ws=`{scheme}://host[:port]/relay`。

**安全语义**：路径自定义是混淆层，不是鉴权；鉴权仍靠 ADMIN_KEY（管理）与 HMAC 挑战应答（中继）。文档必须写明。

## 分工

- [nps-mac](mac.md) build.sh 双 URL 注入、RelayConfig、AdminClient/RelayClient 路径化
- [nps-worker](worker.md) index.mjs 双前缀路由、校验 fail-closed、测试与部署脚本
- [nps-report](report.md) npc URL 路径解析、E2E 脚本路径参数、文档

协调者负责接口一致性复核、共享联调（admin-check + window-test + E2E 本地链路）、六平台重编与 git 提交。
