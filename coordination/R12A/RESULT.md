# R12A 同机监测与构建验收

2026-12-17，macOS arm64，Herdr nps-r02-dev，三位 Pi 使用 zai/glm-5.3。Codex 负责复核、集成和运行验收。

**本地通过**　`GOPROXY=off make local-acceptance` 退出码 0。完整日志保存在本机 `build/pi/R12A/acceptance.log`。构建输出为 `build/NPS Management.app`，本机开发签名。首轮日志 `build/pi/R12A/first-build-failure.log` 记录了 UTF-8 环境下 Shell 变量名与中文括号连写导致的失败。改用 printf 后重新运行全套测试。

| 交付 | 结果 |
|---|---|
| [构建](reports/mac.md) | 13 组配置检查，默认配置可打包并通过签名检查。非法配置不写入 Swift 文件，报错不回显原值 |
| [本地 Worker](reports/worker.md) | 23 项内存 SQLite 测试和 1 项临时 D1、双向 TLS、重启与撤销测试通过 |
| [监测窗口](reports/report.md) | 33 项清单校验、13 项过滤检查通过。隐藏 AppKit 窗口复测错误清空、恢复、在线筛选和退出 |
| 同机联调 | 两个 Go 前台进程独立上报，停掉一个后满 15 秒显示离线，另一端继续刷新。撤销第二端后列表移除它 |
| 中继回归 | Miniflare 11 项通过。未认证端不接收业务帧。管理路径保留，默认页面不接收常见认证头 |
| 离线回归 | Go、Python、Worker、部署工具、30 份模拟报告、采集、签名清单、备份恢复、AppKit 和 WebKit 自检通过 |

运行 `GOPROXY=off make local-presence` 体验同机监测。两个进程都在一台 Mac 上，使用临时身份。未测试真实云端、两台独立 Mac、长期容量、正式签名及公证。R12 的云端管理接口、设备密钥轮换和客户端完整交付仍待完成。详见[下一步](FOLLOWUP.md)。

因当前仓库没有提交基线，另存本轮关键文件的校验清单。可在项目根目录运行 `shasum -a 256 -c coordination/R12A/files.sha256` 复核。
