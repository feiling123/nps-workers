# R07 独立设备离线签名资料与本地回退
代理搁置。只做资产清单文件，不联网、不对外提供服务、不常驻、不配置远端、不部署、不读取真实密钥。仅自造临时数据。测试文件全部放在 build/pi/自己的角色 目录内。不运行 make。批次 R07，请简明实现。
独立的离线工具生成设备签名文件，用户手工导入。外层 JSON 精确四字段 version 数字1、public_key、payload、signature，后三个为标准带填充 Base64，分别是 Ed25519 公钥原始32字节、原始报告 JSON 字节、签名64字节。签名内容为 ASCII 字符串 nps-inventory-v1 后接一个值为0的字节再接 payload 原始字节。payload 是 device_id/platform/architecture/reported_ms 四字段，ID 为 SHA256(公钥原始字节) 前16字节的小写十六进制；完整指纹为全部32字节的小写十六进制。签名仅证明资料来自持有该密钥者，用户独立核对指纹，不是网络授权。
