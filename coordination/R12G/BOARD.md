# R12G · OPEN 流携带目标地址（移除 npc 固定 -target）

上轮 [R12F](../R12F/RESULT.md) 本地收口。所有者决定：npc 不再要求 `-target` 固定后端，默认可访问 npc 当前机器能到达的任意网络（对应需求 R06"访问范围随 NPC 实际可达网络"）。实现方式：mac 端把 SOCKS5/HTTP CONNECT 解析出的目标编码进 OPEN 帧载荷，npc 按流拨号。本批次不联网、不部署、不提交 Git、只使用合成数据。

## 接口契约（三端必须严格一致）

**OPEN 帧载荷（relay-v1 语义升级，帧结构不变）**：UTF-8 文本 `host:port`。
- host：IPv4 点分十进制、DNS 主机名（`[A-Za-z0-9.-]{1,253}`，mac 端归一小写）、IPv6 必须带方括号（如 `[2001:db8::1]`）。host 为 IPv6 且无括号时 mac 端编码前补括号。
- port：1–65535 十进制。载荷为空或解析失败视为非法。
- **mac 端**：SOCKS5（ATYP 0x01/0x03/0x04）与 HTTP CONNECT authority 全部归一为该格式后随 OPEN 发送；载荷超限（>64KiB，实际不可能）不发流。
- **npc 端**：`EventOpen` 新增 `Target string` 字段（OPEN 载荷原文）；relaydemo 用 `net.SplitHostPort` 解析，非法或空载荷 → `ResetStream`；合法则 `net.DialTimeout("tcp", target, 5s)` 拨号，成功 `Accept`（回 ACK），失败 `ResetStream`。**不再有 `-target` 参数**。
- **服务端**：room/frames 对 OPEN 载荷透明转发，行为不变（worker 仅加测试锁定）。mac 发起 OPEN、npc 发起 OPEN 拒绝的语义不变。
- 兼容性：旧 npc（-target 版）会忽略载荷拨固定目标，**三端必须同步更新**，文档注明。撤销、心跳、拆房语义不变。
- 安全：mac 入口仍仅 127.0.0.1；npc 不做目标白名单（按所有者要求默认全网络）；路径与鉴权机制不变。

## 分工

- [nps-mac](mac.md) openStream 目标编码与 ProxyWindow 接线
- [nps-worker](worker.md) OPEN 载荷透传测试与协议文档
- [nps-report](report.md) npc EventOpen.Target、relaydemo 移除 -target、脚本与文档

协调者负责三端一致性复核、本地三进程 E2E（含自定义路径+多目标流）、六平台重编、实现说明文档（docs/operations.md）与 git 提交。
