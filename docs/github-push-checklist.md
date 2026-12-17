# GitHub 推送前占位符与决策清单（R12E/R12F）

推送 GitHub 与 Deploy Button 部署前需人工替换或核对的项。仓库内占位符
一律为合成示例（`*.example.workers.dev`、`www.test.com` 等），不含真实
密钥、账户名或仓库地址；本清单只核对，不改动任何文件。

## 必须人工处理（推送前）

1. **Deploy Button 链接（共两处，需同步）**
   - README.md「一键部署中继到 Cloudflare（Deploy Button）」一节的按钮
     链接：`https://github.com/<你的用户名>/nps-workers`（行内标记
     `<你的用户名>`）。
   - docs/cloud-deploy.md「方式 A」第 1 步部署页 URL：
     `https://github.com/<你的用户名>/<仓库名>`（行内标记
     `<你的用户名>/<仓库名>`）。
   - 若实际仓库名不是 `nps-workers`，两处都要替换并保持一致。
2. **macos/build.sh 中继地址**：默认 `127.0.0.1`（本机联调用）。面向真实
   中继需重编：`RELAY_HOST=<真实中继域名> sh macos/build.sh`（非回环默认
   TLS）；自定义路径时改用完整 URL 注入
   `RELAY_ADMIN_URL=https://<域名>/<admin_path>/` 与
   `RELAY_WS_URL=wss://<域名>/<relay_path>/`（均可选，向后兼容
   RELAY_HOST）。
3. **ADMIN_KEY 生成与保存**：`openssl rand -hex 32` 生成独立随机值
   （32–128 个可见 ASCII、不含空格），经 `wrangler secret put ADMIN_KEY`
   或 Dashboard 加密变量注入；禁止写入仓库、文档、构建参数或安装包，
   由所有者离线妥善保存（配置后管理模式启用，旧注册入口转 403）。
4. **ADMIN_PATH / RELAY_PATH 路径自定义（R12F，防爆破混淆）**：均为
   wrangler vars（非 secret，空串=默认 `/admin`、`/relay`）。取值须匹配
   `^/[A-Za-z0-9_-]{1,32}(/[A-Za-z0-9_-]{1,32}){0,3}$`（总长≤64、无尾
   斜杠），且互不相同、互不为前缀、不撞 `/`、`/register`、`/internal`；
   非法值该族新旧前缀路由全部 503（fail closed）。生成用随机段（如
   `openssl rand -hex 8` 拼成 `/` 前缀段），注入后把两个前缀及完整客户
   端 URL（管理 `https://<域名>/<admin_path>/`、中继
   `wss://<域名>/<relay_path>`）一并离线保存。路径只是混淆层，鉴权仍靠
   ADMIN_KEY 与 HMAC 挑战应答。

## 示例性质，可不改（核对即可）

5. README.md 旧版演示流程与验收命令中的 `<中继域名>`（共 4 处：注册
   URL、`npc -ws "wss://<中继域名>"`、`RELAY_HOST=<中继域名>`、
   `sh scripts/cloud-e2e.sh <中继域名>`）：均为操作说明占位，按实际域名
   代入即可，无需改动文件。
6. docs/cloud-deploy.md 中的 `https://<域名>/` 与示例域名
   `nps-relay.example.workers.dev`（含验收命令）：示例占位，可不改。

## 决策项（不阻塞推送）

7. **LICENSE**：仓库当前没有 LICENSE 文件。本项目未复用上游 nps 代码，
   许可证选择由所有者决定；未决定前 GitHub 按默认版权保留处理（他人无
   再分发权），可推送后再补。
