批次 R04 / report
状态 DONE
改动 仅新增 scripts/test-batch-input.py
结果 用标准库 unittest 与临时目录中的模拟报告程序固化生成器回归：正常 30 条走通，中途非零退出/错 ID/意外字段/非法时间(0、1、未来)/损坏 JSON/无效 UTF-8/platform 数组均拒绝，断言 stdout 无部分输出、stderr 单行不回显输入且无 traceback
测试 python3 -B scripts/test-batch-input.py，通过 8、失败 0
边界 未调用真实离线二进制（按卡用模拟程序）；并发调用与 Windows/Linux 行为未覆盖
阻塞 无
日志 build/pi/report/test-r04.log
