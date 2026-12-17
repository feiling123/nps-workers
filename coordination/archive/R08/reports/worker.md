批次 R08 / worker
状态 DONE
改动 新增 scripts/release-inventory.py、cloud/tests/test_release_inventory.py
结果 仅读 cloud 下 deploy/local/worker 三个 package-lock.json（不读 node_modules、不联网），按锁路径、名称、版本、许可证输出 Markdown 到 stdout，标记缺失许可证/缺失完整性值/非标准来源/缺失版本需人工复核的条目，且从不回显地址、完整性值或令牌，不做法律结论
测试 python3 -B -m unittest cloud.tests.test_release_inventory，通过 4，失败 0（合成正反例 + 真实三锁冒烟：221 条、0 条待复核、无地址泄漏）
边界 未覆盖 lockfileVersion 1 旧格式与许可证兼容性判断；未运行 make、未做网络请求
阻塞 无
日志 build/pi/worker/release-inventory-test-r08.log、build/pi/worker/release-inventory-r08.log
