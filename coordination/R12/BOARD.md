# R12 · 管理密钥与零配置 npc

R11 数据面已收口。本批把使用流程精简为：部署时设置管理员密钥 → macOS 编译时注入中继地址与管理密钥 → 应用内新建/修改/删除 npc 设备密钥并实时查看在线状态 → npc 二进制编译时注入地址与密钥、零参数静默运行。仅本地开发与测试；真实部署仍经 Deploy Button / relay-deploy.sh 由用户执行。

统一契约：relay-v1 帧与 JSON 握手不变（R11）。新增管理 API（全部要求 Authorization: Bearer <ADMIN_KEY>，常数时间比较；ADMIN_KEY 来自 env.ADMIN_KEY，未设置时允许一次 POST /admin/init {"key":"…"} 引导写入索引 DO storage，之后拒绝重复初始化）：
- GET /admin/devices → {"now_ms":int,"devices":[{"device_id","name","created_ms","revoked","online","last_seen_ms","sides":{"npc","mac"}}]}（online = npc 侧已认证存活）
- POST /admin/devices {"name"} → 201 {"device_id","key"(64hex 仅此一次),"name","created_ms"}（密钥由服务端生成，指纹写入房间 storage 与索引）
- POST /admin/devices/:id/rotate → 201 {"device_id","key"}（换指纹并踢掉两端）
- DELETE /admin/devices/:id → 204（删注册并踢两端）
房间内部路由仅经 worker 内部 DO 调用（不对公网路由）：GET /internal/status、POST /internal/revoke。报告写 coordination/R12/reports/角色.md，测试日志放 build/pi/角色。批次 R12。

| 角色 | 任务 | 状态 |
|---|---|---|
| worker | 管理 API、DeviceIndex DO、房间状态/踢线 | 已分配 |
| mac | AdminClient + 管理界面（实时设备列表）、RELAY_ADMIN_KEY 编译注入、npc 跨平台编译脚本与零参数注入 | 已分配 |
