批次 R13B / report
状态 DONE
改动 新建 macos/tests/ProxyListTests.swift；macos/README.md 增「⌘P 多 NPC 独立本机端口」一节
结果 按契约测试 ProxyList：默认三条/名称/端口/模式、非法端口（含全角）与非法密钥校验、端口冲突与同设备拒绝、.demo 实际启动（随机回环端口+POSIX 连通验证）、add/remove、stopAll 保留密钥与 close 清空
测试 未执行（无命令权限；ProxyList 模型由 Codex 实现，编译集与运行由协调者统一安排）
边界 未改模型与生产代码；假设 items/mode/keyHex 可变、LoopbackProxy.port 为 UInt16，冲突以 problem 与不启动双断言覆盖
阻塞 无
日志 无
