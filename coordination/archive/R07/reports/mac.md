批次 R07 / mac
状态 DONE
改动 新增 macos/SignedInventory.swift、macos/tests/SignedInventoryTests.swift（StatusSnapshot.swift 未改）
结果 Foundation+CryptoKit 的 SignedInventory.parse：外层严格四字段（version=1、标准带填充 Base64、公钥 32/签名 64 字节），按 nps-inventory-v1+0x00+payload 验 Ed25519，核对 device_id=SHA256(公钥)前 16 字节并给出 64 字符完整指纹，payload 恰四字段后注入本地 observed_ms 复用 StatusSnapshot.parse（拒绝未来与非法时间）；仅文件解析，不持久化不开窗口
测试 swiftc 编译 SignedInventory.swift+SignedInventoryTests.swift+StatusSnapshot.swift 通过并运行：自造密钥 29 项通过 0 失败（4 正例 + 25 拒绝，退出码 0）；make 未执行（按卡）
边界 签名文件的生成端工具与用户手工导入、指纹人工核对界面未覆盖（协调者负责串联）；不证明设备在线或网络授权
阻塞 无
日志 build/pi/mac/R07-signed-inventory.log
