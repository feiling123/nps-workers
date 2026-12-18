只修改 cloud/relay/multi-proxy-check.mjs。契约见 [BOARD.md](BOARD.md)。任务：

1. 增加同端口重启场景：现有三后端流程中，对 A 条目执行「启动→外部验证连通→停止→等待监听关闭→同端口再启动→再次收发」的断言（通过 multi-proxy-tests 的命令协议扩展 STOP/RESTART 指令或复用现有 stop/restart 逻辑，具体与 mac 卡的 MultiProxyTests 命令协议对齐——先读 macos/tests/MultiProxyTests.swift 的 stdin 命令集，保持驱动端与测试端一致）。
2. 现有三后端隔离/撤销/重启场景不回归；退出码 0。
3. 若 mac 卡改动了 multi-proxy-tests 的参数或命令协议，仅同步驱动端，不改 Swift。

测试日志放 build/pi/worker。不联网。
