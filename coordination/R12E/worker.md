只修改 cloud/relay/（relay.test.mjs）与 docs/admin-management.md、docs/cloud-deploy.md。任务：

1. relay.test.mjs 补 5 个错误码用例（与 index.mjs 现有实现核对后写，暴露实现缺陷则记 BLOCKED 不改行为）：
   - 错误 Bearer → 401 unauthorized；
   - 管理模式已开（ADMIN_KEY 有效）下对 /register/:id 旧注册 → 403；
   - 建满 30 台后第 31 台 POST → 409 limit_reached；
   - 对 revoked 记录 PATCH 改名 → 409 revoked；
   - /Admin/devices（大写 A）→ 404，而 /admin 前缀大小写敏感；register/relay/internal 前缀不区分大小写同样拒绝。
2. 把 R12D 交叉核对的 8 条差异补录进 docs/admin-management.md（401/404 细节、请求体 2048 上限与 400、409 limit_reached、409 revoked、任一房间 internal/status 不可用致 GET /admin/devices 503、/internal/* 公网 404、前缀大小写规则）。沿用现有文风，不新增结论。
3. docs/cloud-deploy.md 增加「两种部署入口的配置关系」小节：根 wrangler.jsonc（Deploy Button 用，main 为 cloud/relay/index.mjs）与 cloud/relay/wrangler.jsonc（relay-deploy.sh 用，main 为 index.mjs）部署同一 Worker「nps-relay」；relay-deploy.sh 的 PAGE_TARGET/PAGE_HTML 只写入子配置，Deploy Button 重新部署会按根配置覆盖回空值，自定义页面部署后应改用 Dashboard → Settings → Variables 维护。不超过 12 行。
4. 全部测试须本地通过：node --test cloud/relay/relay.test.mjs。

测试日志放 build/pi/worker。不改 index.mjs/room.mjs/device-index.mjs 行为。
