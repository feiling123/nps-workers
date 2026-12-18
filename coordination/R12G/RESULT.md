# R12G · OPEN 流携带目标地址（移除 npc 固定 -target）

2026-12-18，macOS arm64，Herdr nps-r02-dev 三位 zai/glm-5.3 Pi 交付，协调者（Codex 本会话）集成、修复、验证与提交。本批基于 R13A/B/C 集成之上（另一协调会话交付，归档提交 abbda3a）。见 [Mac](reports/mac.md)、[Worker](reports/worker.md)、[Report](reports/report.md)。

| 项目 | 本地结果 |
|---|---|
| 协议 | OPEN 帧载荷 = `host:port`（IPv4/域名小写/IPv6 带括号）；服务端零改动（载荷透明），38 项测试含字节级透传断言 |
| mac 端 | `openStream(target:)` 归一编码；⌘P 多代理后端按流传目标；RelayOpenStub 离线断言载荷字节 |
| npc 端 | `-target` 参数移除；EventOpen.Target → SplitHostPort 校验 → DialTimeout 5s → Accept/RESET；访问范围 = NPC 可达网络（R06 语义） |
| 全链路 | proxy-check 全绿（含 150KB 跨帧 E2E、三 NPC 独立后端 A/B/C 按流路由、双 Mac 并发）；local-acceptance 57 项 PASS；go test -race 全绿 |
| 产物 | 六平台以 `https://…/api/` 注入重编（5.2–5.8MB，哈希表已刷新）；device-selfcheck 退出码 0/1/2 复核 |
| 文档 | 新增 docs/operations.md（一页式实现与部署说明：CF 部署/macOS 编译/npc 编译/验收/FAQ）；proxy-relay-plan 协议草案、npc-build、README 同步 |

**协调者修复（8 处）**　main_test dial 签名与事件缺 Target、gofmt、RelayEndToEndTests 探针三处编译错（第 5 次同类 init 闭包捕获/指针/SHA1 括号）、MultiProxyTests 硬编码 127.0.0.1:80 目标改为真实后端传参、proxy-check/multi-mac-check/multi-proxy-check/relay-deploy 打印指令共 5 处 -target 残留。

**兼容性**　R12G 起三端（Worker/Mac/NPC）必须同批构建：旧 npc（-target 版）收到带载荷 OPEN 会忽略载荷拨固定目标，混用静默失败。

**边界**　未在真实设备/真实跨机/真实云端验证；DNS 解析发生在 NPC 侧未实测。

**并行会话说明**　R12G 开发中发现另一协调会话的 R13A/B/C 未提交成果在工作区（多 NPC 端口/双 Mac 并发/基础修复），已拆分为独立提交 abbda3a 归档并更新看板，两线工作无覆盖冲突。
