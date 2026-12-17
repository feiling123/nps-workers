只新增 scripts/test-batch-input.py。用 Python 标准库 unittest 和临时文件为 scripts/batch-input.py 写自动回归，覆盖正常 30 条，以及生成器中途非零退出、返回错 ID、意外字段、非法时间或损坏 JSON 时无部分 stdout，错误不回显输入。模拟运行本机工具，不调真实 NPC，不联网。执行 python3 -B scripts/test-batch-input.py。只写精简测试，不调整产品或共享文件。
另外覆盖无效 UTF-8 和 platform 为数组时只给简短错误，无 traceback。
