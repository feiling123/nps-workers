批次 R13B / mac
状态 DONE
改动 macos/ProxyLoopback.swift、macos/tests/ProxyLoopbackTests.swift
结果 LoopbackProxy 构造器改为 init(port: UInt16 = 0, backend:)：0 保留随机、非零精确绑定 127.0.0.1 指定端口，占用时抛含端口号的中文错误（LoopbackProxyError.portInUse）且不自动换端口；stop 幂等、经信号量等待监听 fd 释放（超时兜底防死锁）后可立即同端口重绑，保留活动连接关闭；测试新增固定端口冲突（报错含端口）、停止后立即重绑、多监听相互独立三组回归，端口均动态获取。
测试 未执行（由协调者统一执行）
边界 未覆盖 1080-1082 固定分配的集成链路（属 Codex 三台集成件）；多线程同时 stop 同一实例时仅首个调用等待释放
阻塞 无
日志 无
