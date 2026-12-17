批次 R03 / worker
状态 DONE
改动 cloud/local/check.mjs
结果 新增可选 --batch：空库先按 R03 契约校验 30 份四字段输入，逐台写入虚构设备与旧/新摘要并逐个只读比对 before/after，重复（含更晚 observed）与过时写不覆盖新值，summary 空库、active 30、停用一台后 404 且其余正常计数正确，全部通过才写 build/batch-output.json（运行前清除陈旧输出），无参数行为不变
测试 node --check 通过；node cloud/local/check.mjs 与 --batch（30 份合成输入）各 1 次 PASS、输出契约核验通过；缺输入、多余参数、坏 ID、非 30 条负例均非零退出且不发布输出
边界 实际离线命令输入的联调与 make local-batch 由协调者串行执行；本机 --batch 自测一度与其重叠，已按指示停止共享 build 读写，共享产物需串行重建
阻塞 无
日志 build/pi/worker/check-noarg-r03.log、build/pi/worker/check-batch-r03.log
