批次 R12D / mac
状态 DONE
改动 macos/README.md 新增「连接真实中继」一节（Pi 交付）；scripts/cloud-e2e.sh 由协调者移入并修正 -wss→-ws（协调者）
结果 云端 E2E 脚本构建段与 RelayEndToEndTests 参数核对一致；macos/README.md 覆盖 RELAY_HOST 校验、TLS 自动开启、⌘D/⌘P 云端用法
测试 协调者代跑：sh scripts/cloud-e2e.sh relay-demo.example.invalid（0/3 构建过、1/3 DNS 失败退出码 6，符合预期）；make preview + sh macos/build.sh 默认回环与 RELAY_HOST=relay-demo.example.invalid（TLS=true 注入验证）各一次，--smoke-test 均退出码 0
边界 未连接真实域名；⌘D/⌘P 的云端交互待真实部署后实机复核
阻塞 无
日志 build/pi/mac/cloud-e2e-invalid.log
