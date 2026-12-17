只新增 docs/cloud-deploy.md（可小修 README.md 的部署链接段，不改其他段）。任务：

1. 通读 cloud/relay/index.mjs 的全部路由（/register/:id、/admin/*、默认页 PAGE_HTML/PAGE_TARGET、/internal/*），与 docs/admin-management.md 交叉核对，把任何不一致列在文档末尾「差异」一节（不改代码）。
2. docs/cloud-deploy.md 内容：
   - 前置：公共 GitHub 仓库（Deploy Button 要求）；ToS 自用范围声明引用 docs/network-access-review.md。
   - 方式 A Deploy Button：README 按钮 → 浏览器登录 → 部署根 wrangler.jsonc（指向 cloud/relay/index.mjs，RELAY/INDEX DO 绑定与 v1/v2 迁移）→ 记录 workers.dev 域名。
   - 方式 B 命令行：sh scripts/relay-deploy.sh（wrangler 登录、PAGE_TARGET/PAGE_HTML_FILE 可选）。
   - 启用管理模式：wrangler secret put ADMIN_KEY（32–128 个可见 ASCII、不含空格、独立随机值；或 Dashboard → Settings → Variables）。未配置时管理接口关闭、旧指纹注册可用；已配置时旧注册返回 403。
   - 部署后验收：sh scripts/cloud-e2e.sh <域名>（未设 ADMIN_KEY 时全自动；已设时按提示走 ⌘D 管理窗口建设备）。
   - 明确未验证项：真实跨机、长期运行、吞吐实测。
3. 每一步给出确切命令行。全文不超过 120 行。

测试日志放 build/pi/worker。不改 cloud/ 源码，不执行 wrangler，不联网。
