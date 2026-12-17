批次 R10 / mac
状态 DONE
改动 新增 macos/PresenceFilter.swift、macos/tests/PresenceFilterTests.swift（未改其他文件）
结果 enum PresenceFilter.rows：按 ID/平台/架构不区分大小写子串搜索（空串匹配全部），mode 0 全部/1 在线/2 离线（非 0/1/2 返回空不猜测），排序为在线优先、lastSeenMS 倒序、ID 升序；只读过滤，无 UI、无网络、无持久化
测试 swiftc 编译 PresenceFilter.swift+PresenceFilterTests.swift+Presence.swift 通过并运行：13 项通过 0 失败（排序 4 + 大小写搜索 3 + 组合与无效 mode 4 + 空/单台快照 2，退出码 0）；make 未执行（按卡）
边界 界面与真实同机进程清单数据未覆盖（卡片注明不做界面）；同刻 lastSeen 仅以 ID 决序，无稳定性兜底（契约 ID 唯一）
阻塞 无
日志 build/pi/mac/R10-presence-filter.log
