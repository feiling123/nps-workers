批次 R07 / report
状态 DONE
改动 仅新增 npc/inventory/main.go、npc/inventory/main_test.go
结果 独立离线签名工具：init 本地生成 Ed25519 私钥仅写新建 0600 文件（不可覆盖、拒绝链接）并只打印完整指纹一行；export 输出一行签名清单（version=1 与公钥/payload/签名标准带填充 Base64，签名内容为 nps-inventory-v1+0x00+payload 原始 JSON 字节，device_id 为 SHA256(公钥)前 16 字节小写十六进制即指纹前 32 位）；export 拒绝符号链接、组/他权限、长度非法与缺失，Windows 明确拒绝，错误不泄露密钥
测试 GOCACHE="$PWD/build/pi/report/cache" GOPROXY=off go test -count=1 ./npc/inventory，通过 5、失败 0；另做真实二进制冒烟 + Python 独立核验指纹/ID/结构/Base64
边界 Windows 拒绝与 Linux 权限语义未在真机验证；payload 取纯 JSON 字节不含行尾换行；跨密钥指纹由用户人工核对未自动化
阻塞 无
日志 build/pi/report/test-r07.log
