批次 R06 / mac
状态 DONE
改动 仅新增 macos/tests/CaptureTests.swift（未改任何已有文件）
结果 独立 @main 异常回归：覆盖首次接受、连续四条、重复、倒序、接收回退、ID/平台/架构改变、11 类非法字段、拒绝后不污染状态、后续正常更新，全部内存合成样本，输出仅一行
测试 swiftc 编译 CaptureTests.swift+LocalCapture.swift+StatusSnapshot.swift 通过，运行 22 项通过 0 失败（退出码 0）；AppKit/GUI 未运行
边界 未覆盖真实匿名管道子进程与采集入口集成（协调者负责串联）；仅测试 accept 语义
阻塞 无
日志 build/pi/mac/R06-capture-tests.log
