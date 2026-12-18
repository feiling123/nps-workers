只修改 cloud/relay/admin-client-check.mjs 与 docs/admin-management.md（一句）。契约见 [BOARD.md](BOARD.md)。任务：

1. admin-client-check.mjs --window-test 扩展刷新场景：桩服务对 GET 列表按调用次数返回不同快照（第一轮 1 台设备 revision 1；此后 revision 2 且设备名变化），驱动窗口两轮刷新后断言进程行为：选中保持（不退出 2）、若子进程暴露草稿保护断言则配合（与 mac 卡的冒烟配合，仅提供数据侧变化）。实现方式参考现有 deviceReads>2 延迟机制，不破坏既有两场景。
2. 现有 R12E/R12C 场景（冲突恢复、401/409、审计）不得回归。
3. docs/admin-management.md「接口」节末补一句：桌面端 5 秒刷新为差异更新，编辑中的表单不被覆盖。

测试日志放 build/pi/worker。不部署、不联网。
