import Foundation
import Darwin

/// M2 回环代理端到端测试：LoopbackProxy 监听 127.0.0.1，假后端为
/// 回环 echo 服务器。编译需要本文件、macos/ProxyLoopback.swift、
/// macos/ProxySession.swift 与 macos/ProxyHandshake.swift。
/// 全程仅本机回环，不访问外部网络。R13B：补固定端口冲突、停止后
/// 立即重绑同端口与多监听独立回归（端口均动态获取，不硬编码）。
@main
struct ProxyLoopbackTests {
    /// 测试内回环 echo 服务器（假后端）。
    final class EchoServer {
        let port: UInt16
        private var listenFD: Int32

        init() throws {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
            var value: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &value, socklen_t(MemoryLayout<Int32>.size))
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = 0
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let bound = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            var accepted = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let named = withUnsafeMutablePointer(to: &accepted) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getsockname(fd, $0, &length)
                }
            }
            let assignedPort = named == 0 ? UInt16(bigEndian: accepted.sin_port) : 0
            guard bound == 0, assignedPort != 0, listen(fd, 16) == 0 else {
                Darwin.close(fd)
                throw CocoaError(.fileReadUnknown)
            }
            listenFD = fd
            port = assignedPort
            DispatchQueue.global().async { [weak self] in
                guard let self else { return }
                while self.listenFD >= 0 {
                    let clientFD = accept(self.listenFD, nil, nil)
                    guard clientFD >= 0 else { return }
                    DispatchQueue.global().async {
                        let connection = TCPConnection(fd: clientFD)
                        while let chunk = connection.read() { connection.write(chunk) }
                        connection.close()
                    }
                }
            }
        }
    }

    static func main() {
        var passed = 0
        var failed = 0

        func check(_ label: String, _ condition: @autoclosure () -> Bool) {
            if condition() { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
        }

        do {
            let echo = try EchoServer()
            // 假后端：忽略目标，一律连到回环 echo。
            let proxy = try LoopbackProxy(backend: { _ in try? TCPConnection(port: echo.port) })

            // SOCKS5 全流程：握手 → 请求 → 数据往返。
            let socksClient = try TCPConnection(port: proxy.port)
            socksClient.write(Data([0x05, 0x01, 0x00]))
            check("SOCKS5 方法应答", socksClient.read(max: 16) == Data([0x05, 0x00]))
            socksClient.write(Data([0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1, 0x1F, 0x90]))
            check("SOCKS5 成功应答", socksClient.read(max: 16)
                  == Data([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]))
            socksClient.write(Data("ping-socks".utf8))
            check("SOCKS5 数据回环", socksClient.read() == Data("ping-socks".utf8))
            socksClient.close()

            // HTTP CONNECT 全流程。
            let httpClient = try TCPConnection(port: proxy.port)
            httpClient.write(Data("CONNECT internal.example:443 HTTP/1.1\r\n\r\n".utf8))
            check("HTTP 建立应答", httpClient.read(max: 128) == ProxyHandshake.httpSuccessReply())
            httpClient.write(Data("ping-http".utf8))
            check("HTTP 数据回环", httpClient.read() == Data("ping-http".utf8))
            httpClient.close()

            // 拒绝路径：非 CONNECT 得到失败应答后连接关闭。
            let rejectClient = try TCPConnection(port: proxy.port)
            rejectClient.write(Data("GET / HTTP/1.1\r\n\r\n".utf8))
            check("HTTP 拒绝应答", rejectClient.read(max: 128) == ProxyHandshake.httpFailureReply())
            check("拒绝后连接关闭", rejectClient.read() == nil)
            rejectClient.close()

            // 后端不可用：SOCKS5 收到失败应答后关闭。
            let deadProxy = try LoopbackProxy(backend: { _ in nil })
            let deadClient = try TCPConnection(port: deadProxy.port)
            deadClient.write(Data([0x05, 0x01, 0x00]))
            check("死后端方法应答", deadClient.read(max: 16) == Data([0x05, 0x00]))
            deadClient.write(Data([0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1, 0x00, 0x50]))
            check("死后端失败应答", deadClient.read(max: 16)
                  == Data([0x05, 0x01, 0x00, 0x01, 0, 0, 0, 0, 0, 0]))
            check("死后端连接关闭", deadClient.read() == nil)
            deadClient.close()

            proxy.stop()
        } catch {
            failed += 1
            print("FAIL: 回环代理启动失败：\(error)")
        }

        // R13B：固定端口、停止后立即重绑与多监听独立（端口均动态获取）。
        do {
            let echo = try EchoServer()
            let first = try LoopbackProxy(backend: { _ in try? TCPConnection(port: echo.port) })
            let fixedPort = first.port
            let warm = try TCPConnection(port: fixedPort)
            warm.write(Data([0x05, 0x01, 0x00]))
            check("固定端口方法应答", warm.read(max: 16) == Data([0x05, 0x00]))
            warm.write(Data([0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1, 0x1F, 0x90]))
            check("固定端口建流应答", warm.read(max: 16)
                  == Data([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]))
            warm.write(Data("ping-fixed".utf8))
            check("固定端口数据回环", warm.read() == Data("ping-fixed".utf8))
            warm.close()

            do {
                _ = try LoopbackProxy(port: fixedPort, backend: { _ in nil })
                failed += 1
                print("FAIL: 固定端口冲突应抛错")
            } catch let error as LoopbackProxyError {
                check("端口冲突报错含端口号", error.localizedDescription.contains("\(fixedPort)"))
            } catch {
                failed += 1
                print("FAIL: 端口冲突应抛 LoopbackProxyError")
            }

            first.stop()
            first.stop() // 幂等
            let rebound = try LoopbackProxy(port: fixedPort, backend: { _ in try? TCPConnection(port: echo.port) })
            check("停止后立即重绑同端口", rebound.port == fixedPort)
            let rebindClient = try TCPConnection(port: rebound.port)
            rebindClient.write(Data([0x05, 0x01, 0x00]))
            check("重绑后方法应答", rebindClient.read(max: 16) == Data([0x05, 0x00]))
            rebindClient.write(Data([0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1, 0x1F, 0x90]))
            check("重绑后建流应答", rebindClient.read(max: 16)
                  == Data([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]))
            rebindClient.write(Data("ping-rebind".utf8))
            check("重绑后数据回环", rebindClient.read() == Data("ping-rebind".utf8))
            rebindClient.close()
            rebound.stop()

            let echoA = try EchoServer()
            let echoB = try EchoServer()
            let proxyA = try LoopbackProxy(backend: { _ in try? TCPConnection(port: echoA.port) })
            let proxyB = try LoopbackProxy(backend: { _ in try? TCPConnection(port: echoB.port) })
            check("多监听端口互不相同", proxyA.port != proxyB.port)
            proxyA.stop()
            let survivor = try TCPConnection(port: proxyB.port)
            survivor.write(Data([0x05, 0x01, 0x00]))
            check("停 A 后 B 方法应答", survivor.read(max: 16) == Data([0x05, 0x00]))
            survivor.write(Data([0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1, 0x1F, 0x90]))
            check("停 A 后 B 建流应答", survivor.read(max: 16)
                  == Data([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]))
            survivor.write(Data("ping-multiple".utf8))
            check("停 A 后 B 数据回环", survivor.read() == Data("ping-multiple".utf8))
            survivor.close()
            proxyB.stop()

            // R12J：同端口反复 启→停→再启（三轮监听，每轮收发验证）。
            let echoR = try EchoServer()
            var listener = try LoopbackProxy(backend: { _ in try? TCPConnection(port: echoR.port) })
            let reusedPort = listener.port
            for round in 1...3 {
                if round > 1 {
                    listener = try LoopbackProxy(port: reusedPort, backend: { _ in try? TCPConnection(port: echoR.port) })
                }
                check("第 \(round) 轮绑定同端口", listener.port == reusedPort)
                let roundClient = try TCPConnection(port: reusedPort)
                roundClient.write(Data([0x05, 0x01, 0x00]))
                check("第 \(round) 轮方法应答", roundClient.read(max: 16) == Data([0x05, 0x00]))
                roundClient.write(Data([0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1, 0x1F, 0x90]))
                check("第 \(round) 轮建流应答", roundClient.read(max: 16)
                      == Data([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]))
                roundClient.write(Data("ping-r\(round)".utf8))
                check("第 \(round) 轮数据回环", roundClient.read() == Data("ping-r\(round)".utf8))
                roundClient.close()
                listener.stop()
            }
            // 停止后其他条目复用该端口。
            let borrower = try LoopbackProxy(port: reusedPort, backend: { _ in try? TCPConnection(port: echoR.port) })
            check("其他条目复用释放端口", borrower.port == reusedPort)
            borrower.stop()

            // R12J：可选认证——SOCKS5（正确凭据通过）。
            let cred = (user: "owner", password: "secret")
            let authed = try LoopbackProxy(credentials: cred, backend: { _ in try? TCPConnection(port: echo.port) })
            let authClient = try TCPConnection(port: authed.port)
            authClient.write(Data([0x05, 0x02, 0x00, 0x02]))
            check("SOCKS5 问候选中 0x02", authClient.read(max: 16) == Data([0x05, 0x02]))
            authClient.write(Data([0x01, 0x05]) + Data("owner".utf8) + Data([0x06]) + Data("secret".utf8))
            check("SOCKS5 认证成功应答", authClient.read(max: 16) == Data([0x01, 0x00]))
            authClient.write(Data([0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1, 0x1F, 0x90]))
            check("SOCKS5 认证后建流应答", authClient.read(max: 16)
                  == Data([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]))
            authClient.write(Data("ping-auth".utf8))
            check("SOCKS5 认证后数据回环", authClient.read() == Data("ping-auth".utf8))
            authClient.close()

            // 错误凭据拒绝并断开。
            let badClient = try TCPConnection(port: authed.port)
            badClient.write(Data([0x05, 0x01, 0x02]))
            check("SOCKS5 错误凭据也选中 0x02", badClient.read(max: 16) == Data([0x05, 0x02]))
            badClient.write(Data([0x01, 0x05]) + Data("owner".utf8) + Data([0x06]) + Data("wrong!".utf8))
            check("SOCKS5 错误凭据拒绝", badClient.read(max: 16) == Data([0x01, 0x01]))
            check("SOCKS5 错误凭据断开", badClient.read() == nil)
            badClient.close()

            // 配置凭据时仅提供 0x00 的客户端被拒。
            let plainClient = try TCPConnection(port: authed.port)
            plainClient.write(Data([0x05, 0x01, 0x00]))
            check("配置凭据时选 0x00 被拒", plainClient.read(max: 16) == Data([0x05, 0xFF]))
            check("被拒后断开", plainClient.read() == nil)
            plainClient.close()
            authed.stop()

            // 可选认证——HTTP CONNECT。
            let httpAuth = try LoopbackProxy(credentials: cred, backend: { _ in try? TCPConnection(port: echo.port) })
            let httpBad = try TCPConnection(port: httpAuth.port)
            httpBad.write(Data("CONNECT 127.0.0.1:\(echo.port) HTTP/1.1\r\n\r\n".utf8))
            check("HTTP 无凭据 407", httpBad.read(max: 256) == ProxyHandshake.httpAuthRequiredReply())
            check("HTTP 407 后断开", httpBad.read() == nil)
            httpBad.close()
            let basic = Data("owner:secret".utf8).base64EncodedString()
            let httpGood = try TCPConnection(port: httpAuth.port)
            httpGood.write(Data("CONNECT 127.0.0.1:\(echo.port) HTTP/1.1\r\nProxy-Authorization: Basic \(basic)\r\n\r\n".utf8))
            check("HTTP 正确凭据建立", httpGood.read(max: 128) == ProxyHandshake.httpSuccessReply())
            httpGood.write(Data("ping-basic".utf8))
            check("HTTP 认证后数据回环", httpGood.read() == Data("ping-basic".utf8))
            httpGood.close()
            httpAuth.stop()

            // R12J：请求日志回调（建立 / 认证失败 / 拒绝）。
            let logLock = NSLock()
            var logged: [ProxyRequestOutcome] = []
            let recorder: (ProxyHandshake.Target?, ProxyRequestOutcome) -> Void = { _, outcome in
                logLock.lock(); defer { logLock.unlock() }
                logged.append(outcome)
            }
            let loggedProxy = try LoopbackProxy(credentials: cred, onRequest: recorder,
                                                 backend: { _ in try? TCPConnection(port: echo.port) })
            let okClient = try TCPConnection(port: loggedProxy.port)
            okClient.write(Data([0x05, 0x01, 0x02]))
            _ = okClient.read(max: 16)
            okClient.write(Data([0x01, 0x05]) + Data("owner".utf8) + Data([0x06]) + Data("secret".utf8))
            _ = okClient.read(max: 16)
            okClient.write(Data([0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1, 0x1F, 0x90]))
            _ = okClient.read(max: 16)
            okClient.close()
            let failClient = try TCPConnection(port: loggedProxy.port)
            failClient.write(Data([0x05, 0x01, 0x02]))
            _ = failClient.read(max: 16)
            failClient.write(Data([0x01, 0x05]) + Data("owner".utf8) + Data([0x06]) + Data("wrong!".utf8))
            _ = failClient.read(max: 16)
            failClient.close()
            loggedProxy.stop()
            let refusedProxy = try LoopbackProxy(onRequest: recorder, backend: { _ in nil })
            let refusedClient = try TCPConnection(port: refusedProxy.port)
            refusedClient.write(Data([0x05, 0x01, 0x00]))
            _ = refusedClient.read(max: 16)
            refusedClient.write(Data([0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1, 0x00, 0x50]))
            _ = refusedClient.read(max: 16)
            refusedClient.close()
            refusedProxy.stop()
            logLock.lock()
            let outcomes = logged
            logLock.unlock()
            check("请求日志记录建立", outcomes.contains(.established))
            check("请求日志记录认证失败", outcomes.contains(.authFailed))
            check("请求日志记录拒绝", outcomes.contains(.refused))
        } catch {
            failed += 1
            print("FAIL: 固定端口场景失败：\(error)")
        }

        if failed > 0 { exit(1) }
        print("PASS: loopback proxy end to end (\(passed) checks)")
    }
}
