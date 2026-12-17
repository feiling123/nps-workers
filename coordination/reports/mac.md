批次 R12E / mac
状态 DONE
改动 macos/AdminWindow.swift 新增 runPresentationChecks（401/403 连接拒绝、409 limit/revoked 提示断言）与 AdminHttpStub 本地回环桩（Pi 交付）；协调者修复三处编译错误（perform 闭包缺 return nil、getsockname 需可变指针、init 闭包捕获未初始化 self）
结果 窗口冒烟新增第二条 PASS（401/403 denial and 409 limit/revoked notices）；各 Failure 分支用户文案齐全
测试 修复后 sh macos/build.sh 0 错误；node cloud/relay/admin-client-check.mjs --window-test 两条 PASS、退出码 0；make admin-check 31 项全过
边界 桩仅回环合成数据；真实云端 401/409 交互待部署后复核
阻塞 无
日志 build/pi/mac/
