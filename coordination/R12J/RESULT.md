# R12J · 代理体验四项：免密启动、端口重启修复、可选认证、请求日志

2026-12-18，macOS arm64，Herdr nps-r02-dev 三位 zai/glm-5.3 Pi 交付，协调者集成、修复与提交。见各角色报告与本仓库提交 b286374。

## 结果

| 项 | 说明 |
|---|---|
| 钥匙串免密 | issue/rotate 成功即写本机钥匙串（GenericPassword、service "nps-workers.device-key"、账户=record_id、WhenUnlockedThisDeviceOnly；SecItem 封装抽为 KeychainStore.swift）；代理标签页自动回填；remove 删除、rotate 覆盖；冒烟含「key store save, overwrite and delete」 |
| 端口重启修复 | LoopbackProxy.stop() 在 lifecycle 锁内显式 Darwin.close(fd)，fdClosed 幂等防双关；cancel 处理器不再触碰 fd；serve 派发改 [weak self] 断引用环；回归：同端口启→停→再启三轮 + 停止后他条目复用（Loopback 51 项） |
| 可选认证 | 每条代理可配置用户名/密码（空=无鉴权不变）；SOCKS5 RFC1929 子协商（[0x00,0x02] 方法集）、HTTP CONNECT Proxy-Authorization Basic；凭据仅内存 |
| 请求日志 | 内存环形 200 条：时间、目标 host:port、结果（建立/拒绝/认证失败）；ProxySession 解析目标处回调上报；代理详情下方实时列表；停止清空；不落盘 |

## 协调者修复

① AdminWindow ProxyTab 参数顺序编译错；② multi-proxy-check 外部探活与 Swift 内部流程竞态（lsof 证实 PASS 行后毫秒级停 A、监听已关而探针被拒）——改为同步协议：测试打印 EXTERNAL_PROBE_READY/A_STOPPED/A_RESTARTED 并在同步点等待 stdin 的 EXTERNAL_DONE，驱动端保持 stdin 开放按标记探活，消除竞态。③ R12K worker 漏删 test_release_inventory.py（空壳脚本残留用例）。

## 验证

构建 0 错误；--smoke-test 5 PASS；window-test 双模式；Loopback 51 项；make check、proxy-check 20 PASS、local-acceptance（R12K 新链）27 PASS exit 0。
