批次 R03 / report
状态 DONE
改动 仅新增 scripts/batch-input.py
结果 标准库 CLI 按契约逐个以 -id 调用离线程序生成 30 份合成报告（ID 为 1..30 的 32 位小写十六进制、顺序递增），逐条校验四字段、平台架构一致性、ID 与时间，全部成功才向 stdout 输出 JSON 数组，任一失败 stdout 为空且 stderr 单行简短不回显原始数据
测试 python3 build/pi/report/selftest.py（真实二进制成功路径 + 11 个模拟失败样本 + 缺参用法），通过 15、失败 0
边界 成功样本来自本机 darwin/arm64 实际离线命令；build/batch-input.json 落盘及跨平台二进制由协调者执行，Windows/Linux 未实测
阻塞 无
日志 build/pi/report/test.log
