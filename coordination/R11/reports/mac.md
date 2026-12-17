批次 R11 / mac
状态 DONE
改动 新增 macos/ProxySession.swift、macos/ProxyLoopback.swift、macos/tests/ProxySessionTests.swift、macos/tests/ProxyLoopbackTests.swift；扩展 macos/ProxyHandshake.swift 两个应答构造
结果 M2 完成：ProxySession 复用 ProxyHandshake 驱动 SOCKS5/HTTP CONNECT 状态机（协议识别、分块、连发切分、失败应答后终结）；LoopbackProxy 仅监听 127.0.0.1，隧道后端以工厂注入（M5 换 relay 客户端），回环 echo 假后端全链路往返
测试 swiftc 编译两组测试并运行：状态机 10 项通过 0 失败；回环端到端 10 项通过 0 失败（SOCKS5/HTTP 握手+数据回环、拒绝断开、后端不可用失败应答）
边界 未接入 relay 客户端与 UI；并发大量连接与慢速对端未压测；curl 实测未执行（用等价原始套接字客户端验证）
阻塞 无
日志 build/pi/mac/R11-proxy-session.log、build/pi/mac/R11-proxy-loopback.log
