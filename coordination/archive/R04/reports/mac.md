批次 R04 / mac
状态 DONE
改动 macos/StatusView.swift、macos/README.md
结果 checkUI 新增 --check-batch-pair 分支：用与手动操作相同的 read/parse/display/apply 路径读取 build/batch-before.json 与 build/batch-after.json，断言第二份较新、第一份未被覆盖、清除后无残留；时间显示改为 UTC 毫秒精度（1 毫秒可区分）并同步更新原样例断言与 README 使用说明
测试 swiftc -typecheck 六文件通过 0 失败；ISO8601 毫秒格式探针 4 项符合预期；make snapshot-check 46 项通过 0 失败；GUI/--smoke-test 按卡未执行
边界 真实 --check-batch-pair 运行未执行（build/batch-before.json 与 batch-after.json 尚未由协调者拆出，且本卡不运行 GUI）；NSOpenPanel 人工路径未实测
阻塞 无
日志 build/pi/mac/R04-typecheck.log、build/pi/mac/R04-format-probe.log、build/pi/mac/R04-snapshot-check.log
