批次 R01 / mac
状态 DONE
改动 macos/StatusSnapshot.swift、macos/StatusView.swift、macos/tests/SnapshotTests.swift
结果 解析新增 SnapshotError 十三类精确中文提示（无效快照、字段类型、时间顺序、格式），界面逐条展示并明确“不代表在线”，只读导入与旧数据清除（选择前 clear、关窗 clear）保持
测试 make snapshot-check 通过 34 项、失败 0；swiftc -typecheck（StatusSnapshot+StatusView 及全 macos 六文件）通过；另对现有 build/status-report.json 只读导入 PASS
边界 StatusView 界面与 checkUI 运行时行为未实机运行（不运行应用、不打包）；StoreTests 未执行
阻塞 无
日志 build/pi/mac/snapshot-check.log
