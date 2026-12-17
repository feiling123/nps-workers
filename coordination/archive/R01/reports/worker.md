批次 R01 / worker
状态 DONE
改动 cloud/worker/index.ts、cloud/worker/test/worker.test.mjs
结果 inventory 只读报告改为契约白名单输出，时间校验安全整数、正数与先后顺序，非法/缺字段/多余列均 404 且错误体不含任何原始数据
测试 make worker-check，通过 7，失败 0
边界 /v1/audit、/v1/summary 的时间字段未加同级校验；D1 真实联调未执行
阻塞 无
日志 build/pi/worker/worker-check.log
