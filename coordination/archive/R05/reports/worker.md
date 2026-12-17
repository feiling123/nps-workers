批次 R05 / worker
状态 DONE
改动 新增 cloud/local/capture.mjs（导出 recordLocal(db,report,now)）
结果 严格四字段验证后首次以 D1 batch 原子写 devices(active)+sync_summaries 返回 registered，后续经同平台同架构且 active 校验、条件 UPSERT（仅严格更新时间、接收时间不回退）并回读确认后返回 updated，过时/重复/回退/停用/字段变更均在写入前抛错
测试 node --check 通过 1；build/pi/worker/capture-mock-test.mjs 纯内存 mock 自测通过 1、失败 0（无 workerd/真实 D1）
边界 真实 D1 SQL 与 foreground 联调未执行（交协调者）；mock 仅为 JS 分支与 SQL 串一致性推演
阻塞 无
日志 build/pi/worker/capture-mock-test.log、build/pi/worker/node-check-r05.log
