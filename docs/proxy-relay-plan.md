# 代理中转实施计划（范围更新 v0.5）

**2026-12-17**　按所有者决定：恢复 R06 本机代理目标，中转层由“公网 VPS”改为 **Cloudflare 服务中转**。本文是需求增量与实施计划，与 [需求规格](../REQUIREMENTS.md) R06、[P5 评审](network-access-review.md)、[开发计划](../DEVELOPMENT_PLAN.md) 配套。代理恢复不影响已验收的离线管理链路；**云端真实联调仍需单独授权**，当前项目纪律（不部署、不改云）在 M6 前继续有效。

## 1. 决定与范围

- 恢复：R06 本机 SOCKS5/HTTP 代理（入口仅在 macOS 本机 127.0.0.1）。
- 中转：Cloudflare 服务（自建 WSS relay 为主线，见 §3 路径 A）。
- 不做：公网 VPS、多租户、公共共享、远程命令执行、流量放大场景。
- 保留：R06 全部安全语义（可见启停、撤销即断、不自动切换、不改系统全局代理）。

## 2. 与原始 nps 的架构映射

| 原始 nps | 本项目对应物 | 状态 |
|---|---|---|
| nps Web 管理端（公网服务器） | macOS 管理应用（inventory/asset/presence 已有 UI 骨架） | 本地可用 |
| nps 服务端隧道聚合（TCP/KCP + vkey） | Cloudflare Worker + Durable Object relay（WSS 分帧） | 待开发（M3） |
| npc 客户端（主动外连、桥接内网） | Go npc 客户端（WSS 出站 + 流多路复用 + 本地回环目标连接） | 待开发（M4，现有 npc/report 仅为离线报告工具） |
| VPS 上的 SOCKS5/HTTP 监听 | macOS 本机 SOCKS5/HTTP 监听（仅 127.0.0.1） | 握手核心已完成（M1） |
| vkey 认证 | 设备注册 + 凭证（D1 存哈希，device_id = SHA256(密钥) 前 32 hex，沿用 R09 约定） | 待开发（依赖 P1-03/05） |
| 流量加密 | WSS（TLS 1.3）+ 应用层分帧 | 随 M3/M4 |

## 3. 实现路径对比

**路径 A（主线）：自建 relay over Workers/Durable Objects + WSS。**
两端都只走 443 出站：npc 维持一条到 CF edge 的 WSS；Mac 应用维持自己的 WSS；每个设备一个 DO “房间”做消息路由。约束与对策：

- 单条 WS 消息上限 1 MiB → 数据帧固定 16–64 KiB 分帧；
- Workers/DO 的 CPU 与时长限制 → 吞吐按 **Mbps 级**设计目标，M6 实测，不承诺大流量；
- 心跳 5 秒，与 R09 在线窗口（15 秒）衔接；
- 优点：完全复用现有 D1/Worker/签名清单/presence/身份链计划，二开属性完整。

**路径 B（对照/降级）：Cloudflare Zero Trust 产品化（Tunnel + WARP）。**
npc 侧跑 cloudflared 私网路由，Mac 侧 WARP 客户端。合规性最好、工作量最小，但放弃自建数据面，管理端退化为配置编排。保留为 A 失败或合规不允许时的替代。

**ToS 风险（必须显式接受）**：[P5 评审](network-access-review.md)已指出 Cloudflare 自助协议 2.2.1(j) 对“提供 VPN/代理服务”的限制，自用场景适用性未确认。路径 A 的开启条件：所有者书面确认接受风险 + 保持个人自用；M6 前不触碰真实云端。

## 4. 协议草案（relay-v1）

- **身份**：device_id = 设备密钥 SHA256 前 32 位小写十六进制（R09 约定）；注册后 D1 仅存凭证哈希；WSS 握手用 HMAC-SHA256 挑战应答，避免长期明文凭证上链路。
- **通道**：每设备一条 npc→edge WSS；Mac 每设备一条 WSS；DO 按设备路由。
- **分帧**（二进制）：`[streamID u32][flags u8][length u16][payload ≤ 64 KiB]`；控制帧 OPEN/CLOSE/RESET/ACK；心跳帧独立。
- **OPEN 载荷**：UTF-8 文本 `host:port`，即本流目标。host 为 IPv4 点分十进制、DNS 主机名（`[A-Za-z0-9.-]{1,253}`，Mac 端归一小写）或带方括号的 IPv6（如 `[2001:db8::1]`，无括号时 Mac 端编码前补齐）；port 为 1–65535 十进制。载荷为空或解析失败视为非法，npc 回 RESET。中继对载荷透明转发；mac 发起 OPEN、npc 发起 OPEN 被拒绝的语义不变。
- **按流拨号**：npc 移除 `-target` 固定后端参数，收到 OPEN 后按载荷 `net.DialTimeout("tcp", target, 5s)` 拨号，成功回 ACK、失败回 RESET。默认访问范围为 npc 本机可达的任意网络（R06：访问范围随 NPC 实际可达性），npc 不做目标白名单，Mac 入口仍仅 127.0.0.1 本机回环。
- **Mac 入口**：127.0.0.1 SOCKS5（无鉴权，仅本机回环）与 HTTP CONNECT，解析为流；目标解析核心即 M1 的 `ProxyHandshake`，SOCKS5 ATYP 0x01/0x03/0x04 与 HTTP CONNECT authority 统一归一为 OPEN 载荷格式（载荷理论上限 64 KiB，实际不可能超限，超限不发流）。
- **版本兼容（R13D）** 握手的 challenge、response、welcome 均要求字符串 `protocol` 为 `nps/2`。不兼容时拒绝新连接，不允许自动降级。二进制帧格式保持不变。R12G 及更早的客户端与新版中继不兼容。版本标记不能代替身份校验。
- **语义**：设备离线/撤销 → 全部流 RESET；代理停止 → 本地监听关闭；不写任何业务内容到 D1（仅计量计数）。

## 5. 分阶段计划（建议 R11+ 卡片，由协调者派发）

| 里程碑 | 内容 | 角色 | 验收 |
|---|---|---|---|
| M1（已完成） | SOCKS5/HTTP CONNECT 握手解析核心 + 纯函数测试 | mac | 28 项测试通过 |
| M2（已完成） | 本机回环入口服务与流映射（仅 127.0.0.1），后端工厂注入 | mac | 20 项测试通过 |
| M3（已完成） | Miniflare 上 DO relay 原型 + 分帧协议合同测试 | worker | 6 项测试通过 |
| M4（已完成） | Go npc 客户端（分帧 + 握手 + 最小 RFC6455 WS，仅 stdlib；握手已对齐 M3 JSON 协议） | report | 34 项测试通过，-race 干净 |
| M5（已完成） | 同机端到端：macOS 入口 ↔ Miniflare relay ↔ npc 模拟进程；代理管理窗口（ChatGPT 风格 SwiftUI）接入应用 | mac | 三进程 E2E 连跑 3 次全过（含 150KB 跨帧） |
| M6（代码就绪，部署待用户登录） | wrangler 一键部署 + 默认页（反代/HTML）+ 注册持久化 + npc wss + mac RelaySocket/wss + RELAY_HOST 编译注入 | 三角色 | 全部本地验证通过；两种部署方式：**Deploy Button**（仓库根 wrangler.jsonc，推 GitHub 后 `https://deploy.workers.cloudflare.com/?url=<仓库>`）与 `sh scripts/relay-deploy.sh` |

M6 验证方式：`sh scripts/cloud-e2e.sh <workers.dev 域名>`（构建测试件→注册→npc→全链路含 150KB 跨帧）。Web 页面：部署时 `PAGE_TARGET=https://…`（反代指定域名）或 `PAGE_HTML_FILE=页面.html`（指定 HTML）。
| M5 | ~~同机端到端模拟~~ 已并入 M5 完成项（含 UI） | 三角色 | 全链路本地验收 |
| M6 | 真实 Cloudflare staging 联调与吞吐实测 | 协调者 | 需解除云禁令 + ToS 风险确认 |

UI 美化（参考 ChatGPT 风格：侧栏、卡片、留白、深色模式）安排在 M5 与代理状态页一并重构，避免两次返工。

## 6. 验收标准（在 R06 基础上增加）

- 启停可见、撤销即断、失败不残留（沿用 R06）；
- 首字节时延与吞吐基线在 M6 实测并登记（预期 Mbps 级）；
- 停止后 D1 无新增业务数据；本地不落任何业务内容；
- 凭证仅存钥匙串；D1 只存哈希。

## 7. 风险与未决

ToS 适用性（路径 A 的硬前置）、DO 计费与吞吐上限、凭证存储与撤销链（P1 依赖）、跨平台 npc（Windows/Linux 未验证）。以上任一项不成立时回落路径 B。

## 8. 当前状态

R13A 将回环联调纳入 `make proxy-check`。Mac 握手读取 `npcOnline` 和 `firstStreamID`，每次开启代理时使用新的一段流编号。固定后端连接成功后 NPC 回复 ACK，失败回复 RESET。Mac 主动离开会结束本次流并保留健康的前台 NPC。撤销、轮换及 NPC 离开仍关闭所有连接。三端需同步升级。当前仅验证固定服务，按请求目标访问设备网络、真实云端联调及吞吐实测仍待完成。

R13B 支持在同一个窗口独立启停多条回环监听，每条绑定一台已授权设备。R13C 在一个房间内保留一条 NPC 连接和两条独立的 Mac 连接。每个 Mac 的流号独立。中继按连接和本地流号查找 NPC 侧唯一编号，响应只回到原连接。单个 Mac 超时或退出只清理自己的流，NPC 掉线会清理所有映射。NPC 并行连接同一固定服务，写入队列满时只复位对应的流。客户端仍共享一条 NPC 上行链路和带宽。

`GOPROXY=off make proxy-check` 默认用系统临时端口避免占用已有监听。在本机 1080 至 1082 空闲时，可在完成构建后运行 `node cloud/relay/multi-proxy-check.mjs --example-ports` 复验默认配置。双客户端场景使用本机两个独立 Swift 进程。并发管理测试在 `make admin-check` 中执行。

### 早期里程碑记录

- M1 完成：`macos/ProxyHandshake.swift` + `macos/tests/ProxyHandshakeTests.swift`（SOCKS5 问候/请求、HTTP CONNECT 解析与应答构造，纯 Foundation，无网络无 UI，28 项测试）。测试命令与日志见 `build/pi/mac/proxy-handshake.log`。
- M2 完成：`macos/ProxySession.swift`、`macos/ProxyLoopback.swift` + 测试（状态机与回环入口，20 项测试，日志 `build/pi/mac/R11-proxy-*.log`）。
- M3/M4 完成：见 coordination/R11/reports/（含 report 握手适配记录）。M4 握手已统一到 M3 的 JSON 文本协议，HMAC 密钥为 SHA256(设备密钥) 全 32 字节（即注册指纹）。
- M5 完成：`macos/RelayClient.swift`（RFC6455 掩码客户端 + JSON 握手 + 帧收发 + 虚拟流，RELAY_DEBUG=1 可开诊断日志）、`npc/relaydemo/main.go`（npc 侧运行器）、`build/pi/mac/relay-server.mjs` + `build/pi/mac/run-e2e.sh`（三进程联调，连跑 3 次全过，日志 `build/pi/R11/e2e.log`）、`macos/ProxyWindow.swift`（ChatGPT 风格代理管理窗口，经 Main.swift 菜单“网络代理…”入口，关闭窗口即停止；后端为内存回显演示，Cloudflare 中继接入留 M6）。
- 其余里程碑未开始；本文取代“代理搁置”结论，P5 评审的复核条件继续有效。
