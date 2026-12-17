只修改 macos/ 下文件（AdminWindow.swift、tests/ 下测试；不改 AdminClient.swift 协议层，除非发现缺陷先写 BLOCKED）。任务：

1. 核对 AdminWindow.swift 对 AdminClient.Failure 各分支的用户可见提示（unauthorized/missing/conflict/invalid/stale/unavailable），确认 401 与 403 均映射到「密钥未授权」类提示且连接窗口（⌘D 未连接态）与操作中均有呈现；缺哪个补哪个，不新增新的错误类别。
2. 为窗口冒烟（--window-test 相关代码路径）补三个断言场景：连接时 401（密钥错误，服务端返回 401）、新建设备 409 limit_reached（提示含「上限」）、对已撤销设备改名 409 revoked（提示含「撤销」或「状态」）。测试服务端仍用 cloud/relay/admin-client-check.mjs 的本地模拟方式（读该脚本了解如何注入状态码；不修改该脚本，需要新场景时在 macos 测试内用本地 HTTP 桩实现）。
3. 现有 R12C 的冲突恢复与断开场景不得回归：运行全部相关 Swift 测试与 --window-test。

测试日志放 build/pi/mac。不改 cloud/、npc/、scripts/。
