批次 R13G / report
状态 DONE
改动 macos/AdminWindow.swift（仅设备详情 SwiftUI）
结果 最近上报后新增网络信息行：公网 IP（可选中文字＋小型复制按钮，离线加「上次」灰标）、归属地（国家码经 zh_CN Locale 转简体中文、省/市保留原文、相邻去重）、网络组织与 AS 号；npc_network 缺失或字段为空时不显示对应行；长 IPv6/组织中段截断并附 help，行随既有 ScrollView 滚动适配小窗口
测试 未执行（无命令权限，协调者编译与 window-test/冒烟核验）
边界 未改主题/时间显示（deviceTime）/其他逻辑/代理/设置；按契约消费 AdminSnapshot.Device.npc_network 与 AdminSnapshot.Network（模型由对应卡落地）
