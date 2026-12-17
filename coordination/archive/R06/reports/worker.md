批次 R06 / worker
状态 DONE
改动 新增 cloud/local/capture-test.mjs（导出 checkCapture(db)）
结果 复用 recordLocal 对已迁移空库断言：无效字段或时间（含未来时间与非安全整数）的首次报告不留任何设备行、正常注册与更新、过期与重复、平台或架构变化、接收时间回退、停用后拒收，且每次失败后存储记录保持原值
测试 node --check cloud/local/capture-test.mjs 通过 1、失败 0；真实本地 D1 集成由协调者执行并全部通过
边界 build/pi/worker 下一次性 mock 自测脚本自身分发有缺陷已弃用（交付文件不受影响）；无其他未覆盖场景
阻塞 无
日志 build/pi/worker/node-check-r06.log
