# R12F · 自定义管理路径与中继路径（防爆破）

2026-12-17，macOS arm64，Herdr nps-r02-dev 三位 zai/glm-5.3 Pi 交付，协调者集成、修复与提交。见 [Mac](reports/mac.md)、[Worker](reports/worker.md)、[Report](reports/report.md)。

| 项目 | 本地结果 |
|---|---|
| 服务端双前缀 | `ADMIN_PATH`/`RELAY_PATH` wrangler vars（空=默认 /admin、/relay）；设置后旧前缀族 404；非法/冲突 fail-closed 503；前缀边界精确（/adminpathx 不匹配） |
| 客户端编译注入 | macOS `RELAY_ADMIN_URL=https://www.test.com/adminpath/`（⌘D）与 `RELAY_WS_URL=wss://www.test.com/api/`（⌘P）注入验证通过；npc `build-npc.sh` 直接接受完整 URL 带路径 |
| relay 测试 | 30 项全过（+8：双前缀端到端、旧前缀 404、非法 503、冲突 503、边界、管理模式经管理 API 建设备后走自定义隧道） |
| 窗口测试 | admin-client-check 默认+`--admin-path /owner-console` 双模式各两条 PASS；窗口本地演示消费透传前缀 |
| 本地隧道 E2E | 三进程（Miniflare RELAY_PATH=/tunnel + npc ws://…/tunnel/ + Swift 全链路含 150KB 跨帧）通过；旧 /relay 404 验证 |
| npc URL 解析 | 五形态（wss/https/ws/http/裸 host:port）+ IPv6 修复，go test -race 全绿；六平台以 /api/ URL 重编并刷新产物表 |
| 部署脚本 | relay-deploy.sh 支持 `ADMIN_PATH=/x RELAY_PATH=/y` 透传并打印接入 URL；cloud-e2e.sh 可选第二参数 |

**协调者修复的 Pi 交付缺陷（7 处）**　① index.mjs `relay[1]` 沿用旧正则下标但 relayShape 返回数组——所有中继连接路由到名为 "npc"/"mac" 的错误房间（全量旧用例 denied）；② reroute 手工重建 Request 丢 WebSocket upgrade，改 `new Request(url, request)`；③ admin-client-check.mjs 丢失演示设备 seed；④ admin() 鉴权先于路径形状校验，向扫描者泄露 401，改为形状先验（防爆破语义）；⑤ 三个测试 token 低于 ADMIN_KEY 32 字符下限造成假通过/失败；⑥ npc IPv6 `[[::1]]:443` 双括号；⑦ ws_tls_test 重名测试与两处 Swift init 闭包捕获/指针错误（与 R12E 同类）。另按卡片纪律新增：sh 脚本 `$VAR` 后跟全角标点必须 `${VAR}`（本批次零复发）。

**安全语义**　路径自定义是混淆层，鉴权仍靠 ADMIN_KEY（管理）与 HMAC 挑战应答（中继）；文档已声明。

**边界**　未部署真实 Cloudflare；routes() 的模块级缓存仅单实例验证；真实设备运行未测。
