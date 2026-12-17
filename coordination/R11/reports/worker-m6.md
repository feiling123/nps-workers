批次 R11 / worker（M6 服务端）
状态 DONE
改动 新增 cloud/relay/wrangler.jsonc；修改 cloud/relay/index.mjs（默认页：PAGE_HTML 原样、否则 PAGE_TARGET 反代透传方法/请求体/除 host 外请求头且 redirect 手动、否则中文默认说明页，/relay 与 /register 行为未放宽）、cloud/relay/room.mjs（注册表 put 到 DO storage、验证内存未命中回读缓存、拆房断开不删除）、cloud/relay/relay.test.mjs（新增 3 测试）
结果 wrangler dry-run 通过（RELAY DO + 双 vars 绑定，11.98KiB）；9/9 测试全绿：默认页/自定义中文页与 /relay 升级共存、反代经 outboundService 拦截实测路径查询请求体头与 301 透传、unsafeEvictDurableObject 后指纹哈希仍可完成握手
测试 node --test cloud/relay/relay.test.mjs 通过 9 失败 0；wrangler deploy --dry-run 通过 1 失败 0（dry-run 缓存 .wrangler 已清理，未部署未联网）
边界 未部署真实 Cloudflare、未测真实上游延迟与重定向链、PAGE_TARGET 生产语义与撤销链待 M6 联调确认
阻塞 无
日志 build/pi/worker/relay-test-r11.log、build/pi/worker/wrangler-dryrun-r11.log
