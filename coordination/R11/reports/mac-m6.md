批次 R11 / mac（M6 Cloudflare 接入，代码就绪）
状态 DONE（真实部署待用户登录/推送 GitHub）
改动 新增 macos/RelaySocket.swift（NWConnection TLS/明文双模式）、build/pi/mac/run-e2e-cloud.sh、**仓库根 wrangler.jsonc（Deploy Button 配置，main 指向 cloud/relay）**；修改 macos/RelayClient.swift（host/tls 参数）、macos/ProxyWindow.swift（双模式 UI：密钥输入+指纹注册+真实中继）、macos/build.sh（RELAY_HOST/RELAY_PORT/RELAY_TLS 编译注入生成 RelayConfig）、macos/tests/RelayEndToEndTests.swift（host/tls 参数）、scripts/relay-deploy.sh（一键部署）、README.md（Deploy Button 与三步接入说明，修正“网络代理未开放”旧表述）、docs/proxy-relay-plan.md
结果 一键部署两种形态：① Cloudflare 官方 **Deploy Button**——代码推 GitHub 后访问 https://deploy.workers.cloudflare.com/?url=<仓库>（根 wrangler.jsonc 已就绪，DO 绑定+PAGE_HTML/PAGE_TARGET 变量）；② 命令行 scripts/relay-deploy.sh。默认页面支持指定 HTML 或反代指定域名；mac 端 RELAY_HOST 编译注入 + wss/RelaySocket + UI 密钥/注册/启停
测试 最终回归全过：握手 28 + 状态机 10 + 回环 10 + 本地三进程 E2E + Miniflare 9 + Go 39；根配置 wrangler deploy --dry-run 通过（12.03KiB，DO+双 vars，缓存已清理）；部署脚本 vars 写入逻辑副本验证；应用 19 文件 typecheck 通过
边界 真实部署未执行（Deploy Button 需先推 GitHub；CLI 需浏览器登录 wrangler）；PAGE_TARGET 反代仅 Miniflare outboundService 实测；GitHub 上传由用户执行（build/ 已 gitignore，无凭证入库）
阻塞 需用户：推送到 GitHub（README 内 Deploy Button 链接需替换 <你的用户名>）→ 点击按钮部署 → run-e2e-cloud.sh 验收
日志 build/pi/R11/verify-final.log、build/pi/R11/verify-m6.log
