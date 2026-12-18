批次 R13E / worker
状态 DONE
改动 scripts/test-macos-config.py（整文件重写，其余零触碰）
结果 离线检查打包脚本：注入旧 RELAY_HOST/PORT/TLS/ADMIN_URL/WS_URL 合成值后断言不生成且不引用 build/relay-config/RelayConfig.swift、合成地址与路径在 stdout/stderr/xcrun 记录中零泄漏，替身 xcrun 拦截的 swiftc 源列表必含 macos/AppSettings.swift 与 macos/SettingsWindow.swift；保留旧开头的临时目录、构建路径与 cd 结构，plutil/codesign/file/xcrun 全为替身、不真编译、不断言打包退出码
测试 未执行（协调者运行 python3 -B scripts/test-macos-config.py；对当前仍含注入的 build.sh 将按新契约失败，待 mac 卡落地后转绿）
边界 仅临时隔离目录，不读仓库 build/、不联网、无真实密钥；未触碰 macos/ 及其他文件
