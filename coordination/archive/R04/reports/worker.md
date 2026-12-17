批次 R04 / worker
状态 DONE
改动 cloud/local/check.mjs
结果 --batch 空库先验 /v1/audit 为空，再批量写入 52 个合成事件（13 组同刻各四条、成功只配 ok、失败覆盖全部 7 种原因、policy_change 带版本列、login 无设备、部分失败无 actor），以独立排序期望逐行核对最新 50 条的顺序与四字段投影且敏感标记列不外泄；已有测试与无参数行为不变
测试 node --check cloud/local/check.mjs，通过 1，失败 0
边界 按指示未实跑 --batch 与 D1/worker 联调（交协调者串行）；仅另有纯内存逻辑推演，未触任何共享 build 文件
阻塞 无
日志 build/pi/worker/node-check-r04.log
