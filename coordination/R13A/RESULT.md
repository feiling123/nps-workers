# R13A 本地故障修复

2026-12-18 · 基线 `58de995` · macOS arm64 · Herdr 会话 `nps-r02-dev`。三个 Pi 按[分工](BOARD.md)并行修改，Codex 审核差异、集成并执行测试。

| 交付方 | 本轮结果 |
|---|---|
| [nps-mac](reports/mac.md) | 启动中可以取消，过期回调不能恢复运行，断开时清除运行状态，关窗清空设备密钥。 |
| [nps-worker](reports/worker.md) | Mac 握手获得 NPC 在线状态，未认证或离线对端不能建流。Mac 离开时结束旧流、保留健康的前台 NPC。撤销和轮换仍断开双方。 |
| [nps-report](reports/report.md) | 固定后端连接成功才发送 ACK，连接失败返回 RESET。移除结束的本地连接，最多保留 256 个已结束流的状态。 |
| Codex | 在主线程确认启动有效才创建监听，停止时关闭已有连接。等待后端 ACK，失败或超时拒绝请求。中继给新 Mac 分配后续流编号，丢弃旧 ACK。修复 Wrangler 相对路径和退出码、双端配置断言，增加自动联调。 |

集成中发现 NPC 的第一版修改使原有两个流状态测试失败。最终保留状态表对未知流和非法转换的拒绝，仅在客户端读取时过滤已结束流的迟到帧。入站待确认与出站待确认分开表示。各角色短报告记录交付时的状态，最终行为以本页与源码为准。

## 验证范围

- 在隔离源码副本执行 `GOPROXY=off make local-acceptance`，退出码 0。管理和中继 41 项、同机监测 24 项、批量报告、签名清单、恢复、AppKit 与 WebKit 自检通过。日志位于 `build/pi/R13A/acceptance.log`。
- `GOPROXY=off make proxy-check` 覆盖握手 28 项、状态机 10 项、回环 10 项，以及同一个前台 NPC 上的取消、固定后端拒绝、再次连接、150 KB 跨帧回显和管理员删除。无 NPC 时另测启动失败。使用自定义路径、临时 Miniflare 和合成密钥。
- `GOPROXY=off go test -race -count=1 ./npc/...` 通过。设备运行器由三端联调覆盖。macOS、Linux、Windows 各 arm64 / amd64 交叉编译成功，未注入密钥，未验证其他平台的原生运行。
- Wrangler 只使用临时目录内的替身，核对路径含空格、部署失败退出码和自定义地址。未访问 Cloudflare。
- 产物在 `build/pi/R13A/`。本机构建的预览应用使用回环配置和临时签名，保留原有构建目录中的应用。

## 使用边界

Worker、NPC、Mac 应同步更新。Mac 依赖 welcome 中的 npcOnline 和 firstStreamID，旧版 Worker 不兼容。NPC 始终连接启动时的固定服务，未实现随请求切换目标。前台进程退出后仍需手动重启。真实云端、双机长期稳定性和真实用量均未验收。本轮不改变管理版验收表。
