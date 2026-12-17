# R12B 设备身份与管理
本地开发，合成数据，禁止联网、部署、读取凭证或无关文件。三位 Pi 仅按卡片指定范围修改，测试由协调者运行。只在终端简短汇报。
管理列表 JSON 示例 {"now_ms":19000,"devices":[{"record_id":"11111111111111111111111111111111","device_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","name":"Mac","created_ms":1000,"revoked":false,"online":true,"last_seen_ms":18000,"sides":{"npc":true,"mac":false}}]}。record_id 在轮换时稳定，device_id 随密钥变化。last_seen_ms 未上报用 0。online 等于 sides.npc。ID 各自唯一且 32 位小写 hex，名称去空白后 1 至 64 Unicode 标量且无控制字符。最多 30 台，不展示任何密钥。管理 Secret 运行时提供，不编入程序。
