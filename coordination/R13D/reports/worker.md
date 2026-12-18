批次 R13D / worker
状态 DONE
改动 cloud/relay/room.mjs、cloud/relay/relay.test.mjs
结果 BUG-04 严格兼容：challenge 与 welcome 均带字符串 protocol="nps/2"，response 缺失/旧版（nps/1）/类型错误（数字、null）一律拒绝该未认证连接（回 {"type":"denied","reason":"incompatible"} 后 4001 关闭，不降级、不影响房间其余连接），HMAC 与角色/其余字段未动；denied 不带 protocol；转发、存活、持久化、鉴权算法均未改
测试 未执行（协调者运行 node --test cloud/relay/relay.test.mjs；answerChallenge 助手三步校验并携带 nps/2，原错误凭证/未注册场景补带 protocol 使其仍因凭证拒绝，新增 1 用例覆盖四类非法版本+凭证拒绝对照+兼容成功）
边界 三端同步：Go/Swift 客户端需同步发送并校验 protocol 字段，旧客户端将被拒；managed 模式凭据查询路径未加新分支
阻塞 无
日志 无
