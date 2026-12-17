批次 R12E / worker
状态 DONE
改动 cloud/relay/relay.test.mjs 新增 5 个错误码用例（89 行）；docs/admin-management.md 补录差异；docs/cloud-deploy.md 新增「两种部署入口的配置关系」小节
结果 22 项测试全过（17+5）：错误 Bearer 401、管理模式旧注册 403、第 31 台 409 limit_reached、revoked 改名 409、/Admin 大小写 404；文档明确根/子 wrangler 配置部署同一 Worker 与 PAGE_* 覆盖陷阱
测试 node --test cloud/relay/relay.test.mjs 22/22
边界 未改 index.mjs 行为（按卡）；PAGE_* 覆盖陷阱仅文档化，未演练双入口交替部署
阻塞 无
日志 build/pi/worker/
