只修改 cloud/relay/relay.test.mjs、docs/proxy-relay-plan.md。契约见 [BOARD.md](BOARD.md)。任务：

1. relay.test.mjs 新增用例：mac 发起 OPEN 携带载荷（如 `127.0.0.1:9090` 与 `[::1]:443` 两形态），npc 侧收到的帧载荷与标志完全一致（字节级断言）；OPEN 无载荷同样透传（兼容旧测试）；DATA/CLOSE/RESET 载荷透传不回归。现有 30 项不得回归。
2. docs/proxy-relay-plan.md §4 协议草案更新：OPEN 帧载荷定义（host:port 格式、IPv6 括号、域名小写归一、空/非法载荷 npc 回 RESET）、npc 按流拨号与 5 秒超时、`-target` 参数移除、三端同步升级要求、R06 访问范围语义（npc 可达网络即默认范围、入口仅本机回环）。改动不超过 20 行，保持现有文风。
3. 核对 frames.mjs/room.mjs 现有实现确无载荷相关分支需要改动（只读核对；发现不一致写 BLOCKED 不改代码）。

测试日志放 build/pi/worker。不改 index.mjs/room.mjs/frames.mjs。
