批次 R02 / worker
状态 DONE
改动 cloud/worker/index.ts、cloud/worker/test/worker.test.mjs
结果 /v1/audit 与 /v1/summary 逐行白名单投影（仅 SQL 选定列）并整批校验枚举、成功/原因组合、时间、计数与重复状态，任一损坏统一 503 data_unavailable 不含部分数据，空结果、鉴权与 /v1/inventory 404 约定不变
测试 make worker-check，通过 13，失败 0
边界 total=0 依卡片仅负数/非安全整数未判非法；D1 真实联调未执行
阻塞 无
日志 build/pi/worker/worker-check-r02.log
