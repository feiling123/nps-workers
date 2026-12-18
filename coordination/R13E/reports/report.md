批次 R13E / report
状态 DONE
改动 macos/AdminWindow.swift（仅 DetailPanel 起至文件末尾）
结果 DetailPanel 去 760 上限弹性撑满（设备/代理卡同享）；ProxyTab 经 GeometryReader 传入可用高度，请求日志 minHeight 88、maxHeight 随窗口自适应（96–720）；日志行时间/结果列 fixedSize、长目标中段截断加 help、内容右移 10pt 避开滚动条
测试 未执行（无命令权限，协调者跑 window-test/冒烟核验）
边界 未改业务逻辑、上方视图、设置/色调/顶部导航；小窗口滚动、输入框等宽与「可选」占位保留
