# Cloudflare 只读管理端 · macOS 一键入口

在 Finder 双击仓库根目录的 [Cloudflare 管理端.command](../../Cloudflare%20管理端.command)。默认按回车执行本地检查。支持 Node.js 24 及以上和 npm，本轮使用 Node.js 26。依赖缺失时从 npm 按锁文件安装，禁用安装脚本。后续运行使用项目内的 Wrangler 4.175.0，不要求全局安装。

## 本地验证

终端可运行 `make deploy-check`。仅使用 example.json，忽略正式配置。入口先测试配置边界、Worker 类型及管理员查询，再执行 Wrangler 离线打包、临时本地 D1 两次迁移和一次视图查询。D1 需要临时回环端口。检查结束清理本轮临时目录，Wrangler 日志仅保存在被忽略的 build/wrangler-logs 中。请勿外发原始日志。

独立的 `make local-inventory` 和 macOS 隐藏窗口验证见[第五轮报告](../../docs/verification-05.md)。这条流程用本机测试脚本登记临时数据，不能据此认定真实设备已上线。

## 发布模式的前置条件

本轮没有执行远程发布。工具只发布现有的只读管理员 Worker，依赖预先准备的专用 D1、Cloudflare Access 应用及域名。不会自动创建账户、数据库、管理员或 MFA 策略，不提供 NPC 注册或远程控制端点。

需要发布时，将 [example.json](example.json) 复制为同目录 settings.local.json 并替换六个字段。该本地文件已加入 Git 忽略列表。不要在其中写入密码、令牌、私钥或登录 Cookie。

| 字段 | 用途 |
|---|---|
| workerName | 计划使用的独立只读管理 Worker 名称，3～48 个小写字母、数字或连字符 |
| databaseId | 专用 D1 的小写 UUID，准备应用仓库 cloud/migrations 下的迁移 |
| adminHost | 已由 Access 保护的专用自定义域名，不带协议、端口、路径或通配符 |
| issuer | Access 团队 HTTPS 来源，不加末尾斜杠 |
| audience | Access 应用 AUD，64 位小写十六进制 |
| ownerSub | 预先批准的管理员主体标识，限单一所有者 |

使用已独立登录的 Wrangler。多账户时使用 CLOUDFLARE_ACCOUNT_ID 指明目标。Chrome 的网页登录不等于 CLI 登录。工具不读取浏览器资料，不代为登录。身份应用、管理员主体和 MFA 策略的正确性无法通过本地模拟确认。

## 发布行为与失败处理

只有显式选择 publish 才进入发布分支。通过本地检查后，脚本核对登录和唯一账户，展示账户与 D1 尾号、Worker 名称及域名。需要在交互终端输入完整域名确认，空输入取消。随后执行远程 D1 迁移和严格模式发布。此操作可能更新同名 Worker 及域名绑定，请事先核对专用资源并准备恢复点。默认关闭 workers.dev 和预览 URL。

迁移与发布是两次独立操作。若迁移成功但部署失败，数据库不会自动回退。需先查明已应用迁移与当前发布版本，再决定是否重试。工具不删除远程数据。发布后仍需用授权账户验证 /v1/me 和 /v1/summary，未通过前不得标记真实联调完成。

参考 [Wrangler Worker 命令](https://developers.cloudflare.com/workers/wrangler/commands/workers/)、[D1 CLI](https://developers.cloudflare.com/d1/wrangler-commands/)及 [workers.dev 路由](https://developers.cloudflare.com/workers/configuration/routing/workers-dev/)。
