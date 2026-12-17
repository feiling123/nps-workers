# R12E · 管理链路错误码补全与设备端试运行准备

2026-12-17，macOS arm64，Herdr nps-r02-dev 三位 zai/glm-5.3 Pi 交付，协调者集成、修复与提交。见 [Mac](reports/mac.md)、[Worker](reports/worker.md)、[Report](reports/report.md)。

| 项目 | 本地结果 |
|---|---|
| relay 错误码测试 | 22 项全过（+5：401/403/409 limit_reached/409 revoked/大小写 404） |
| 管理窗口错误呈现 | window-test 两条 PASS（R12C 冲突恢复 + 新增 401/403 拒绝与 409 提示断言）；make admin-check 31 项过 |
| 设备端自检 | scripts/device-selfcheck.sh（参数校验、ready 观察窗口、退出码 0/1/2），不可达路径实测 FAIL |
| 发布清单 | docs/github-push-checklist.md：6 项推送前人工核对（链接、RELAY_HOST、ADMIN_KEY、LICENSE 等） |
| 文档 | admin-management.md 补录 8 条差异中的核心项；cloud-deploy.md 增加双部署入口配置关系（PAGE_* 覆盖陷阱） |
| 协调者修复 | Pi 交付物四处真实缺陷：AdminWindow 三处编译错误（perform 返回值、getsockname 可变指针、init 闭包捕获 self）；device-selfcheck.sh 两处全角标点变量名 bug（同类问题已第三、四次出现——已加入卡片纪律：sh 脚本内 \$VAR 后禁止直接跟全角标点） |

**边界**　仍无真实云端部署、跨机或真实设备验证。所有错误码场景基于本地模拟。

**后续 R12F**　所有者要求：/admin 默认管理 URI 部署时可自定义防爆破；macOS 编译期指定管理完整 URL（如 https://www.test.com/adminpath/），npc 编译期指定中继完整 URL（如 https://www.test.com/api/）。已立卡派发。
