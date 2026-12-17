只修改 cloud/relay/（index.mjs、relay.test.mjs、admin-client-check.mjs、wrangler.jsonc）、根 wrangler.jsonc、scripts/relay-deploy.sh、docs/admin-management.md、docs/cloud-deploy.md。契约见 [BOARD.md](BOARD.md)。任务：

1. index.mjs：按契约实现 ADMIN_PATH/RELAY_PATH（env 读取、单次校验、缓存结果）。路由替换第一段前缀；设置后旧默认前缀族 404；非法值新旧前缀族均 503 fail closed；自定义前缀精确匹配区分大小写。`/register`、`/internal`、默认页逻辑不动。/admin/init 旧引导若存在则随管理族前缀走（核对实际实现）。
2. relay.test.mjs：新增不少于 8 个用例——默认路由回归；自定义 ADMIN_PATH 列表与审计可达（带 ADMIN_KEY）；旧 /admin 404；自定义 RELAY_PATH 双端握手可达；旧 /relay 404；格式非法 503；路径互相冲突 503；前缀边界（/adminpathx 不匹配）。现有 22 项不得回归。
3. admin-client-check.mjs：支持 `--admin-path <path>` 参数（桩服务按该前缀路由），供协调者联调自定义路径窗口测试。
4. 根 wrangler.jsonc 与 cloud/relay/wrangler.jsonc：vars 增加 `"ADMIN_PATH": ""`、`"RELAY_PATH": ""`（保留注释）。relay-deploy.sh：新增 ADMIN_PATH/RELAY_PATH 环境变量透传写入子配置（与 PAGE_* 同机制），部署完成打印两前缀及接入 URL 示例；命令示例同步更新。`$VAR` 后跟全角标点必须 `${VAR}`。
5. 文档：admin-management.md 增加「自定义路径」节（两变量、格式、fail-closed 语义、混淆非鉴权声明）；cloud-deploy.md 在 ADMIN_KEY 节后增加「路径加固」小节（生成示例 `openssl rand -hex 4`、relay-deploy.sh 透传、Dashboard Variables 设置、重部署覆盖提醒）。

测试日志放 build/pi/worker。不部署、不执行 wrangler。
