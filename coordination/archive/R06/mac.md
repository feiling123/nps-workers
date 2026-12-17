只新增 macos/tests/CaptureTests.swift，独立 @main，覆盖 LocalCapture 首次、连续四条、重复、倒序、接收回退、ID/平台/架构改变、非法字段、拒绝后不污染状态、后续正常更新。用 swiftc 与 StatusSnapshot.swift LocalCapture.swift 编译自测，输出简短。不要改已有文件。
