# 云端部署指南（发布准备稿）

面向所有者的 GitHub 发布与 Cloudflare 部署准备。本批次只做发布前的本地准备与验证：不联网、不运行 wrangler、不提交 git，文中命令均未实际执行。示例域名与密钥一律为合成占位（如 `nps-relay.example.workers.dev`）。

## 前置

1. **公共 GitHub 仓库**：Deploy Button 的 `url` 参数须指向公共仓库，配置位于仓库根 `wrangler.jsonc`（`main: cloud/relay/index.mjs`，DO 绑定 `RELAY`/`INDEX`，迁移 `v1`/`v2`）。推送与 git 操作由所有者完成。
2. **ToS 与自用范围**：部署仅限所有者个人自用、单用户、入口只在本机回环（SOCKS5/HTTP 127.0.0.1）。Cloudflare 自助订阅协议 2.2.1(j) 对以服务提供 VPN 或类似代理的用途设限，本场景适用性尚未确认，以[网络访问评审](network-access-review.md)（决定为暂缓）为准；适用性确认前不得当作对外服务开放。
3. **密钥纪律**：`ADMIN_KEY` 与设备密钥只在运行时提供，禁止写入仓库、文档、构建参数或安装包。

## 方式 A：Deploy Button（浏览器内完成，免本机工具）

1. 推送后打开部署页（占位符替换为实际仓库；README 部署段有同名按钮）：
   `open "https://deploy.workers.cloudflare.com/?url=https://github.com/feiling123/nps-workers"`
2. 按 Cloudflare 页面引导登录账号并确认部署。部署内容即根 `wrangler.jsonc`：`cloud/relay/index.mjs` 入口、`RelayRoom`/`DeviceIndex` 两个 Durable Object、`v1`/`v2` 迁移。
3. 记录部署输出中的 workers.dev 域名（形如 `https://nps-relay.example.workers.dev`，示例）。
4. 快速检查：浏览器访问 `https://<域名>/`，应见落地页（内置说明页，或 `PAGE_HTML`/`PAGE_TARGET` 所配页面）。

## 方式 B：命令行 wrangler

需 Node.js 24+ 与 `cloud/deploy/node_modules` 内的 wrangler；未登录时脚本引导浏览器登录，日志在 `build/pi/R11/deploy.log`。

```sh
sh scripts/relay-deploy.sh                                   # 默认部署（内置落地页）
PAGE_TARGET=https://example.com sh scripts/relay-deploy.sh   # 默认页面反代到指定域名
PAGE_HTML_FILE=path/index.html sh scripts/relay-deploy.sh    # 默认页面改为指定 HTML
ADMIN_PATH=/a1b2c3d4 RELAY_PATH=/e5f6a7b8 sh scripts/relay-deploy.sh   # 自定义管理/中继前缀
```

注意：`PAGE_HTML_FILE` 会把 `cloud/relay/wrangler.jsonc` 重写为纯 JSON（丢注释）；脚本部署该配置（与根配置同一 Worker 名 `nps-relay`），完成后打印旧版注册与两端接入示例。

## 两种部署入口的配置关系

根 `wrangler.jsonc` 供 Deploy Button 使用，`main` 为 `cloud/relay/index.mjs`；`cloud/relay/wrangler.jsonc` 供 `relay-deploy.sh` 使用，`main` 为 `index.mjs`。两者声明同一 Worker 名 `nps-relay` 及相同的 DO 绑定与迁移，指向同一份入口代码。`relay-deploy.sh` 的 `PAGE_TARGET`/`PAGE_HTML` 只写入子配置；此后再用 Deploy Button 按根配置重新部署，会把页面变量覆盖回空值。自定义页面在部署完成后应改用 Dashboard → Settings → Variables 维护，不依赖任一仓库配置。

## 启用管理模式（ADMIN_KEY）

```sh
openssl rand -hex 32   # 生成独立随机值（示例输出 64 个 hex 字符，满足约束）
cloud/deploy/node_modules/.bin/wrangler secret put ADMIN_KEY --config cloud/relay/wrangler.jsonc   # 在仓库根目录执行
```

- 也可在 Dashboard → Settings → Variables 添加加密变量 `ADMIN_KEY`。
- 取值约束：32–128 个可见 ASCII（0x21–0x7E）、不含空格；格式不符时管理端点返回 503。
- 未配置：管理接口关闭（`/admin/*` 返回 404），旧版指纹注册可用（`POST /register/:id` → 204）。
- 已配置：旧注册返回 403，托管设备使用独立 `managed:` 房间；两种模式记录隔离，移除 Secret 即切回旧模式。接口语义见[管理说明](admin-management.md)。

## 路径加固（可选）

默认 `/admin` 与 `/relay` 是扫描器常扫路径，可用两个非 secret 变量换成不易猜中的前缀：

```sh
openssl rand -hex 4        # 生成 8 个 hex 字符，用作一段式前缀，如 /a1b2c3d4
ADMIN_PATH=/a1b2c3d4 RELAY_PATH=/e5f6a7b8 sh scripts/relay-deploy.sh
```

- 取值格式与冲突规则见[管理说明](admin-management.md)的「自定义路径」一节；非法取值会让该族路由 503。
- 也可在 Dashboard → Settings → Variables 直接设置 `ADMIN_PATH`/`RELAY_PATH`，保存后即生效。
- 脚本透传只写入子配置；之后再用 Deploy Button 按根配置重新部署会把两个变量覆盖回空值、恢复默认路径，长期自定义应在 Dashboard 维护。
- 路径混淆不是鉴权：管理仍需 `ADMIN_KEY`，中继仍需 HMAC 握手认证。

## 部署后验收

```sh
sh scripts/cloud-e2e.sh nps-relay.example.workers.dev   # 替换为实际域名
```

- 未设 `ADMIN_KEY`：全自动（构建测试件 → 注册指纹 → npc 以 wss 接入 → macOS SOCKS5/HTTP 全链路含 150KB 跨帧），日志在 `build/cloud-e2e/`。
- 已设 `ADMIN_KEY`：注册返回 403，脚本提示改用 macOS 应用 ⌘D 管理窗口创建设备后再验证。
- 需 macOS、Go 与 Xcode 命令行工具；只访问命令行指定的中继域名与本机回环。

## 未验证项

真实跨机（两台物理机经公网）、长期运行、吞吐实测均未验证；ToS 适用性未决（见前置）。本文命令未执行，首次真实部署由所有者按上列步骤逐条运行并记录结果。

## 差异：`cloud/relay/index.mjs` 路由与 `docs/admin-management.md` 交叉核对

未发现语义冲突；以下为代码行为与管理文档不一致或未覆盖处（本批次不改代码）：

1. Bearer 凭证错误返回 401 `unauthorized`；文档只写「使用 Bearer 请求头鉴权」，未列 401。
2. `/admin/*` 带查询串、路径形状或方法不符一律 404；接口表未说明这些拒绝。
3. 管理请求体超过 2048 字节、或对 rotate/DELETE 携带请求体返回 400（空体或非 JSON 体经名称校验返回 400 `invalid_name`）；文档未提及。
4. 创建第 31 台返回 409 `limit_reached`；文档表格只写「最多 30 条」，未列 409。
5. 对已撤销（revoked）记录执行改名返回 409 `revoked`；文档未提及。
6. 任一托管房间 `/internal/status` 不可用会使整个 `GET /admin/devices` 返回 503；文档仅从客户端角度写「列表读取失败会清空显示」。
7. 公网 `/internal/*` 一律 404；`/internal/credential/:id`（索引 DO）与 `/internal/status`、`/internal/revoke`（房间 DO）为 DO 内部接口，文档未覆盖。
8. 入口对 `/admin` 前缀区分大小写（`/Admin/*` → 404），对 `register`/`relay`/`internal` 前缀不区分大小写拒绝；文档未说明。
