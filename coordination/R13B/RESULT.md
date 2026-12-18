# R13B 多 NPC 独立端口

2026-12-18 · 基线 `58de995` 加 R13A 工作区改动。Herdr 会话 `nps-r02-dev` 的三个 Pi 按[分工](BOARD.md)并行交付。Codex 集成 macOS 列表和窗口、Swift 跨进程测试、构建入口与文档。

- [nps-mac](reports/mac.md) 实现固定回环端口、冲突提示和停止后重绑。
- [nps-worker](reports/worker.md) 编写临时中继和三个独立 NPC 的测试驱动。
- [nps-report](reports/report.md) 编写列表测试和使用说明。

按 ⌘P 可逐条配置不同设备，默认端口为 1080、1081、1082。同窗口不允许同一设备重复启动。关闭窗口停止全部监听并清除密钥，应用退出后不保存配置。使用设备密钥决定实际对应的 NPC。每台只连接其启动时选择的固定服务。

## 本地验证

- 代理握手 28 项、状态机 10 项、回环 22 项、代理列表 37 项通过。AppKit 窗口通过切换、增删和关窗检查。测试截图在 `build/pi/R13B/snapshot.png`，地址来自本机测试配置。
- `GOPROXY=off make multi-proxy-build` 后运行 `node cloud/relay/multi-proxy-check.mjs --example-ports`，分别从 127.0.0.1 的 1080、1081、1082 收到独立测试服务的 A、B、C 响应。停止 A、撤销 B、重新启动 A 期间 C 仍可收发。最后关窗断开所有连接。
- 完整回归使用临时端口，结果与 [R13C](../R13C/RESULT.md) 一起归档。桌面端和 NPC 进程均在同一台 Mac 上运行，未使用真实网络、云端或设备密钥。
