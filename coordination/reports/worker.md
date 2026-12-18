批次 R12I / worker
状态 DONE
改动 cloud/relay/admin-client-check.mjs（--window-test 增加快照推进：第 3 轮起版本 2→3 改名，验证刷新轮间客户端行为）；docs/admin-management.md（差异刷新一句）
结果 既有冲突恢复/401/409/审计场景不回归；新增 advanced 断言通过（协调者修正推进时序：第 3 轮恰为断开场景，推进移至延迟前且条件按到达序计）
测试 window-test 默认+/owner-console 双模式退出 0
边界 桩侧仅提供数据变化，客户端断言在 App 冒烟
阻塞 无
日志 build/pi/worker
