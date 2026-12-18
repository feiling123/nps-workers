批次 R12H / mac
状态 DONE
改动 macos/AdminWindow.swift（AdminView 重做为三区布局：顶栏连接胶囊+地址、260pt 侧栏搜索+两行式设备行、详情卡片+操作+审计表、未连接居中面板、VisualEffectView 侧栏材质）、macos/Main.swift（移除 WKWebView/dashboard 加载、启动即展示管理主窗口、⌘D 改「显示管理窗口」、冒烟重写）、macos/build.sh（去 dashboard 嵌入与断言）（Pi 交付；协调者修复 @State 宏不可用——CLT 工具链无 SwiftUI 宏插件，草稿状态改 model @Published；.sidebar ShapeStyle 缺失改 NSVisualEffectView 桥接）
结果 主窗口为真实管理端，深浅模式自动；冒烟含「未连接空态」「桩连接渲染列表」新断言
测试 sh macos/build.sh 0 错误；--smoke-test 全过（6 PASS）；admin-client-check --window-test 两条 PASS；make proxy-check 20 PASS；make local-acceptance 61 PASS exit 0
边界 布局未经真人视觉走查（协调者模型无图像输入）；真实中继连接后的实际观感待所有者反馈
阻塞 无
日志 build/pi/mac、build/pi/R12H-acceptance.log
