批次 R09 / mac
状态 DONE
改动 新增 macos/Presence.swift、macos/tests/PresenceTests.swift（未改其他文件）
结果 Foundation 的 Presence.parse 严格解析监测清单：顶层恰两字段、每设备恰六字段，ID 32 位小写十六进制不重复，平台/架构合法，now_ms 与 last_seen_ms 为正整数且不倒置，samples 正整数，online 必须与 0≤差<15000 毫秒窗口判定一致，超 30 台或额外字段整体拒绝；无网络、无 UI、无持久化
测试 swiftc 编译 Presence.swift+PresenceTests.swift 通过并运行：31 项通过 0 失败（5 接受含 0/14999/15000 边界与空清单 + 26 拒绝，退出码 0）；make 未执行（按卡）
边界 Node 父程序双向 TLS、证书指纹派生 device_id 与 5 秒采集节奏不在本卡范围（只做清单解析）；清单无字节上限（契约未规定，未自造限制）
阻塞 无
日志 build/pi/mac/R09-presence.log
