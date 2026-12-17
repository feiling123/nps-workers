批次 R09 / worker
状态 DONE
改动 新增 cloud/local/presence-worker.mjs
结果 默认导出 fetch 仅有 POST /observe（精确三字段与枚举校验、Date.now() 唯一时间、原子 UPSERT 首写样本 1 且同平台架构才递增、他人少于 30 台才新注册、读回确认后 204 空正文；非法 400、字段冲突或满 30 台 409、DB 错 503）与 GET /list（按 ID 排序、now_ms 与 online 按 0≤时差<15000、损坏数据整批 503）；未知路由 404，不下发任何数据
测试 node --check cloud/local/presence-worker.mjs，通过 1，失败 0
边界 UPSERT/读回 SQL 实跑与 Miniflare 联调未执行（按指示交协调者）；409 错误码语义需外层确认
阻塞 无
日志 build/pi/worker/node-check-r09.log
