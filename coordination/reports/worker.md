批次 R12F / worker
状态 DONE
改动 cloud/relay/index.mjs（ADMIN_PATH/RELAY_PATH 双前缀路由、fail-closed 503、reroute 重写回规范路径）、relay.test.mjs +8 用例、admin-client-check.mjs --admin-path、双 wrangler.jsonc vars、relay-deploy.sh 透传、文档（Pi 交付；协调者修复 relay[1]→relay[0] 房间名 bug、reroute 改 new Request(url, request) 保 WS upgrade、恢复演示设备 seed、admin() 形状先于鉴权、测试 token 长度与旧注册断言）
结果 30 项测试全过：自定义 ADMIN_PATH/RELAY_PATH 端到端、旧前缀 404、非法 503、冲突 503、前缀边界
测试 node --test relay.test.mjs 30/30；admin-input+audit 9/9；make admin-check 39 项
边界 真实 Cloudflare 环境变量行为待部署复核；routes() 模块级缓存在单实例内验证
阻塞 无
日志 build/pi/worker/
