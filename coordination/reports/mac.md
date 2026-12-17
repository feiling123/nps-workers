批次 R12F / mac
状态 DONE
改动 macos/build.sh（RELAY_ADMIN_URL/RELAY_WS_URL 双 URL 注入与严格校验）、RelayConfig 八字段、AdminClient 四元组构造+duplicated()、AdminWindow/Main 自定义路径透传、ProxyWindow/RelayClient 路径化（Pi 交付；协调者补齐 --admin-path 透传消费与 peer 构造修复）
结果 RELAY_ADMIN_URL=https://www.test.com/adminpath/ 与 RELAY_WS_URL=wss://www.test.com/api/ 注入验证通过（TLS 自动、尾斜杠归一）；窗口测试默认+自定义路径双 PASS
测试 sh macos/build.sh 双模式 0 错误；admin-client-check --window-test 默认/自定义均 0；--smoke-test 0
边界 真实云端管理窗口交互待部署复核
阻塞 无
日志 build/pi/mac/
