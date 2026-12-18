批次 R13E / mac
状态 DONE
改动 macos/ProxyWindow.swift（仅 ProxyWindow 类及其下方视图）
结果 移除强制 darkAqua 与全部硬编码 RGB/白色背景（窗口 windowBackgroundColor、配置卡 controlBackgroundColor、侧栏 NSVisualEffectView sidebar 材质），行/启动按钮改强调色、停止改系统红色、监听地址强调色，删除 relayEndpoint 域名/URI 文本及其悬浮提示；按钮回调与共享状态未动
测试 未执行（协调者核验）
边界 文件前半部分（控制器）未触碰；127.0.0.1 本机端口标签按功能信息保留
阻塞 无
