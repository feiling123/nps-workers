# 环境资源登记

以下均为规划名。没有创建或绑定真实云端资源。环境间不共享数据库、命名空间、账号令牌或设备资料。

| 环境 | Worker | DB（D1） | PRESENCE（SQLite 后端 DO） | R2 |
|---|---|---|---|---|
| 本地 | 无，离线预览 | 测试使用内存 SQLite | 未启用 | 未启用 |
| 测试 | nps-management-test | nps-meta-test | 测试 Worker 私有命名空间 | 未启用 |
| 正式 | nps-management-prod | nps-meta-prod | 正式 Worker 私有命名空间 | 未启用 |

非敏感配置示例为环境名 test、审计保留天数 30、统计时区 UTC。后续接入时需核对目标环境和绑定标识，缺失时报告不可用，禁止自动切换正式资源。本地迁移测试不验证 D1 服务兼容性。

## 只读管理 Worker

[入口](index.ts)提供四个只读 GET 路径，单条报告见下文。/v1/me 返回管理员角色、服务域名和过期时间。/v1/summary 按授权状态聚合设备数，不表示实时在线。/v1/audit 只返回最近 50 条操作的时间、类别、结果及原因码。处理器无设备写入、远程命令、转发或代理接口。

本地测试使用随机生成的测试签名密钥和 SQLite 适配器。在 cloud/worker 目录运行 `npm ci --ignore-scripts` 还原依赖，在根目录运行 `make worker-check` 执行锁文件检查、TypeScript 检查和测试。测试机为 Node 26.11.1，需支持直接加载 TypeScript 和 node:sqlite。

拟使用管理员独立的 Cloudflare Access 应用保护只读入口。ADMIN_HOST 为管理主机名，ACCESS_ISSUER 为团队 HTTPS 来源，ACCESS_AUD 标识该应用，OWNER_SUB 为预先批准的管理员标识。DB 为对应环境的 D1 绑定。环境未配置时拒绝提供数据。测试不读取账户及浏览器资料。应用不保存用户令牌。

设计参考 [Cloudflare 验证 Access 身份](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/authorization-cookie/validating-json/)与[强制 MFA](https://developers.cloudflare.com/cloudflare-one/access-controls/policies/mfa-requirements/)。签名校验只验证已签发的应用身份，无法替代在独立 Access 策略中配置及验证 MFA。Access 作为管理身份来源是本轮建议，尚未配置。桌面账户卡片为独立演示，不共享身份。管理员首次登录、双机撤销、真实过期、D1 绑定和计量均未联调。

## 导出单条只读报告

新增第四个 GET 路径 `/v1/inventory/{device_id}`。沿用原有管理员检查。通过 0003 视图只返回授权有效且有成功记录的设备 ID、平台、架构、记录时间及接收时间。无法确认有效记录时不返回旧报告。此接口不提供注册、写入或在线判定。

本地运行时的开发依赖单独锁定在 [cloud/local](../local/package.json)。运行时只使用测试签名和临时 D1，没有连接已登录账户。第三份迁移需与前两份一同验证。参见[本地验证说明](../../docs/verification-05.md)。
