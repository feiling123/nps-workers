只修改 npc/relay/（client.go、frame 相关测试）、npc/relaydemo/main.go、scripts/cloud-e2e.sh、scripts/device-selfcheck.sh、scripts/build-npc.sh、docs/npc-build.md、README.md。契约见 [BOARD.md](BOARD.md)。任务：

1. npc/relay：`Event` 新增 `Target string` 字段（仅 EventOpen 有值，其余空）。acceptOpen 把 OPEN 帧载荷原文放入 Event.Target；载荷为空时 Target 为空（是否 RESET 由调用方决定，relaydemo 处理）。流表与 ACK/RESET 逻辑不变。EventOpen 不自动回 ACK 的 ManualAck 语义不变。
2. npc/relaydemo：删除 `-target` 标志与固定目标逻辑。EventOpen 时解析 `event.Target`：空或 `net.SplitHostPort` 失败或端口 0 → 打印一行错误到 stderr 并 `ResetStream`；合法 → `net.DialTimeout("tcp", target, 5*time.Second)`，成功 `Accept`，失败 `ResetStream`。每流成功不打印；README 用法与文件头注释同步。
3. Go 测试：EventOpen.Target 载荷传递用例（IPv4/域名/带括号 IPv6/空载荷）；relaydemo 无独立测试（由协调者 E2E 覆盖）。`go test -race ./npc/...` 全绿。
4. 脚本：cloud-e2e.sh 的 npc 启动去掉 `-target`（目标由 Swift 测试的 OPEN 载荷提供）；device-selfcheck.sh 去掉 `-target 127.0.0.1:9` 参数（保留显式 -ws/-key 模式与 ready 观察逻辑）；build-npc.sh 头部注释与尾行用法去掉 -target 表述。
5. 文档：docs/npc-build.md「设备端运行」改为按流目标说明（npc 访问其可达网络、入口仅管理端本机回环）；README 旧版演示流程 npc 行与 -target 相关表述更新。

纪律：`$VAR` 后跟全角标点必须 `${VAR}`。不改 cloud/、macos/。测试日志放 build/pi/report。
