批次 R08 / mac
状态 DONE
改动 新增 macos/Recovery.swift、macos/tests/RecoveryTests.swift（未改 NotesStore/Asset 等既有文件）
结果 enum Recovery：seal 每次生成全新随机 256 位密钥仅以标准 Base64 恢复码单独返回，AES-GCM 加密、固定版本头明文前缀并参与认证、创建时间置于密文 envelope，超 8 MiB 抛错；open 拒绝超限、版本头不符、结构损坏、非法恢复码、认证失败（错误码或篡改同归 tampered）、创建时间在未来或超 30 天；不读写文件、无 UI
测试 swiftc 编译 Recovery.swift+RecoveryTests.swift+NotesStore.swift+Asset.swift 通过并运行：16 项通过 0 失败（5 正例 + 11 拒绝，含过期/未来/错误码/篡改/垃圾内容）；make 未执行（按卡）
边界 界面与恢复码人工传递流程未覆盖（卡片注明界面由协调者实现）；seal 侧超 8 MiB 路径未实测（与 open 同一错误）
阻塞 无
日志 build/pi/mac/R08-recovery.log
