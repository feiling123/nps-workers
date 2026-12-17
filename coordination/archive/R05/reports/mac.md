批次 R05 / mac
状态 DONE
改动 新增 macos/LocalCapture.swift（未改其他文件）
结果 纯 Foundation 的 LocalCapture：默认 init()，mutating accept(_ data: Data, now: Date) throws 复用 StatusSnapshot.parse 校验单条五字段快照，要求同一 ID、平台架构一致、reportedAt 严格递增、observedAt 不回退，全部通过才更新 private(set) latest/count，失败状态不变；无 UI、无持久化、无网络
测试 swiftc -typecheck macos/LocalCapture.swift + StatusSnapshot.swift 通过 0 失败；自测探针（仅 build/pi/mac）13 项通过 0 失败（含 8 类拒绝与失败后状态保持）
边界 未做真实匿名管道子进程串联与应用入口集成（协调者负责）；未编译进 app 产物、未运行 GUI
阻塞 无
日志 build/pi/mac/R05-typecheck.log、build/pi/mac/R05-probe.log
