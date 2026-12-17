# R12B 设备管理验收记录

2026-12-17，macOS arm64，Herdr nps-r02-dev，三位 Pi 均为 zai/glm-5.3。协调者负责管理服务、macOS 客户端、演示、联调及复核。复核报告见 [mac](reports/mac.md)、[worker](reports/worker.md)、[report](reports/report.md)。

| 本地范围 | 已验证结果 |
|---|---|
| Swift 列表协议 | 17 项通过，含额外字段、重复 ID、撤销状态、非法时间和数量限制 |
| Swift 与本地管理接口 | 合成管理员身份，错误凭证和跳转拒绝，创建、改名、换钥、删除和再次读取通过 |
| Worker 与中继 | 17 项通过，含 3 组名称校验、轮换并发、两端断开、旧凭证失效、另一设备不受影响、索引重建和 31 个并发请求最多登记 30 台 |
| AppKit | 本地管理窗口载入临时设备，断开后清空列表和凭证；普通管理窗口初始状态为未连接 |
| Wrangler | 根配置和 cloud/relay 配置分别 dry-run，均包含 RELAY 和 INDEX 绑定 |

初次轮换因空请求体校验误判返回 400，改为限制实际读入长度。跨设备隔离断言移到索引实例回收前，回收后独立核对离线和记录恢复。上述结果仅覆盖本地测试。没有真实部署、跨机或长期用量测试，没有逐项手工点击界面。

与原 R12 方案的差异包括预置管理员 Secret、禁用公开首次初始化、禁止把管理员凭证写入安装包。新增稳定 record_id，原 device_id 随密钥变化。已启用管理模式的设备与旧版注册分开管理，索引为唯一验证材料来源。没有改造后台静默客户端。

复核命令见[管理说明](../../docs/admin-management.md)。关键文件摘要见 [files.sha256](files.sha256)，可在仓库根目录执行 `shasum -a 256 -c coordination/R12B/files.sha256`。本机日志在 build/pi/R12B。后续见[任务建议](FOLLOWUP.md)。

最后一次 `GOPROXY=off make local-acceptance` 退出码 0，包含管理演示窗口自检、本机监测、离线清单、备份恢复与 WebKit 回归。日志为 `build/pi/R12B/acceptance.log`。
