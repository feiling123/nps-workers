批次 R13A / mac
状态 DONE
改动 macos/ProxyWindow.swift
结果 ProxyController 新增 starting 状态与代次校验：启动中可 stop/关窗取消、迟到成功回调被拒绝并清理 relay/监听、监听创建失败也会关闭中继、意外断开经 setCloseHandler 回主线程复位运行状态、关窗清空设备密钥、连接/运行期禁用模式切换与密钥编辑；start/stop/running/listenPort API 保持不变。
测试 未执行（由协调者统一执行）
边界 演示模式为同步启动，无代次路径；UI 渲染、断线与取消路径未实测；未写新测试文件（按卡片约定）
阻塞 无
日志 无
