批次 R02 / mac
状态 DONE
改动 macos/StatusSnapshot.swift、macos/StatusView.swift、macos/tests/SnapshotTests.swift
结果 只读窗口新增“对比另一份报告”：沿用原校验与 64KiB 限制，仅同设备可比较，给出较新/相同/较旧/同时间内容冲突及平台/架构变化；对比失败即清空旧结论不误报，关闭清空两份数据、不持久化、不推断在线
测试 make snapshot-check：46 项通过、0 失败（原 34 + 新增纯函数 12）；swiftc -typecheck 六文件通过；应用未运行
边界 未实测 NSOpenPanel 人工选文件与真实窗口关闭路径（按要求不自行运行应用），留给协调者 --smoke-test 收口
阻塞 无
日志 build/pi/mac/R02-snapshot-check.log、build/pi/mac/R02-typecheck.log
