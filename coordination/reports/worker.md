批次 R12D / worker
状态 DONE
改动 新增 docs/cloud-deploy.md（68 行）；协调者修正其中 wrangler secret put 的 --config 相对路径
结果 部署两方式（Deploy Button/命令行）、ADMIN_KEY 约束与两种注册模式、验收命令与未验证项齐备；与 cloud/relay/index.mjs 路由交叉核对列出 8 条文档未覆盖差异（401/404/400/409/503 细节、大小写、/internal 内部接口），不改代码
测试 文档型交付，命令未执行（按卡不联网不跑 wrangler）；构建产物由协调者复核
边界 首次真实部署由所有者执行并记录；8 条差异留待下批补进 admin-management.md
阻塞 无
日志 无
