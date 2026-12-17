import Foundation

/// 代理入口握手核心测试。独立命令行程序，编译仅需要本文件与
/// macos/ProxyHandshake.swift。不接触网络，报文均为自造样本。
@main
struct ProxyHandshakeTests {
    static func main() {
        var passed = 0
        var failed = 0

        func check(_ label: String, _ condition: @autoclosure () -> Bool) {
            if condition() { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
        }

        func reject(_ label: String, _ verdict: ProxyHandshake.Verdict, _ expected: ProxyHandshakeError) {
            if case .rejected(let error) = verdict, error == expected { passed += 1 }
            else { failed += 1; print("FAIL: \(label) 实际 \(verdict)") }
        }

        // SOCKS5 问候。
        check("问候不完整等待", ProxyHandshake.socksGreeting(Data([0x05])) == .needMore)
        check("问候方法不足等待", ProxyHandshake.socksGreeting(Data([0x05, 0x02, 0x00])) == .needMore)
        check("问候接受无鉴权", ProxyHandshake.socksGreeting(Data([0x05, 0x02, 0x00, 0x02]))
              == .greetingAccepted(consumed: 4))
        reject("问候无 0x00 拒绝", ProxyHandshake.socksGreeting(Data([0x05, 0x01, 0x02])), .noAcceptableMethod)
        reject("版本非 5 拒绝", ProxyHandshake.socksGreeting(Data([0x04, 0x01, 0x00])), .badVersion(4))

        // SOCKS5 请求：IPv4、域名、IPv6 与拒绝路径。
        let ipv4 = Data([0x05, 0x01, 0x00, 0x01, 1, 2, 3, 4, 0x00, 0x50])
        check("IPv4 目标解析", ProxyHandshake.socksRequest(ipv4)
              == .connect(target: .tcp(host: "1.2.3.4", port: 80), consumed: 10))
        let domain = Data([0x05, 0x01, 0x00, 0x03]) + Data([11]) + Data("example.com".utf8) + Data([0x01, 0xBB])
        check("域名目标解析", ProxyHandshake.socksRequest(domain)
              == .connect(target: .tcp(host: "example.com", port: 443), consumed: 18))
        check("域名不完整等待", ProxyHandshake.socksRequest(domain.dropLast(3)) == .needMore)
        var ipv6 = Data([0x05, 0x01, 0x00, 0x04])
        ipv6 += Data(repeating: 0, count: 15)
        ipv6 += Data([0x01, 0x00, 0x50])
        check("IPv6 全写形式解析", ProxyHandshake.socksRequest(ipv6)
              == .connect(target: .tcp(host: "0:0:0:0:0:0:0:1", port: 80), consumed: 22))
        reject("BIND 命令拒绝", ProxyHandshake.socksRequest(Data([0x05, 0x02, 0x00, 0x01, 1, 2, 3, 4, 0, 80])),
               .commandNotSupported(2))
        reject("地址类型拒绝", ProxyHandshake.socksRequest(Data([0x05, 0x01, 0x00, 0x02, 0x00])),
               .addressTypeNotSupported(2))
        reject("空域名拒绝", ProxyHandshake.socksRequest(Data([0x05, 0x01, 0x00, 0x03, 0x00, 0x01, 0xBB])),
               .emptyHost)
        reject("保留位非零拒绝", ProxyHandshake.socksRequest(Data([0x05, 0x01, 0x01, 0x01, 1, 2, 3, 4, 0, 80])),
               .malformed)

        // 连发切分：问候后紧跟请求，用 consumed 正确分段。
        let pipelined = Data([0x05, 0x01, 0x00]) + ipv4
        if case .greetingAccepted(let consumed) = ProxyHandshake.socksGreeting(pipelined) {
            check("连发数据按 consumed 切分", ProxyHandshake.socksRequest(pipelined.dropFirst(consumed))
                  == .connect(target: .tcp(host: "1.2.3.4", port: 80), consumed: 10))
        } else { check("连发数据按 consumed 切分", false) }

        // HTTP CONNECT。
        let http = Data("CONNECT example.com:8443 HTTP/1.1\r\nHost: example.com\r\n\r\nextra".utf8)
        check("HTTP 目标与 consumed", ProxyHandshake.httpConnect(http)
              == .connect(target: .tcp(host: "example.com", port: 8443), consumed: 56))
        check("HTTP 缺省端口 443", ProxyHandshake.httpConnect(Data("CONNECT example.com HTTP/1.1\r\n\r\n".utf8))
              == .connect(target: .tcp(host: "example.com", port: 443), consumed: 32))
        check("HTTP IPv6 方括号解析", ProxyHandshake.httpConnect(Data("CONNECT [::1]:8443 HTTP/1.1\r\n\r\n".utf8))
              == .connect(target: .tcp(host: "::1", port: 8443), consumed: 31))
        check("HTTP 头不完整等待", ProxyHandshake.httpConnect(Data("CONNECT a:1 HTTP/1.1\r\n".utf8)) == .needMore)
        reject("非 CONNECT 方法拒绝", ProxyHandshake.httpConnect(Data("GET / HTTP/1.1\r\n\r\n".utf8)),
               .notConnectMethod("GET"))
        reject("端口越界拒绝", ProxyHandshake.httpConnect(Data("CONNECT h:99999 HTTP/1.1\r\n\r\n".utf8)),
               .badPort("99999"))
        reject("端口非数字拒绝", ProxyHandshake.httpConnect(Data("CONNECT h:abc HTTP/1.1\r\n\r\n".utf8)),
               .badPort("abc"))
        reject("HTTP/1.0 拒绝", ProxyHandshake.httpConnect(Data("CONNECT h:1 HTTP/1.0\r\n\r\n".utf8)),
               .malformed)
        reject("无括号 IPv6 归为空主机拒绝", ProxyHandshake.httpConnect(Data("CONNECT ::1:1 HTTP/1.1\r\n\r\n".utf8)),
               .emptyHost)
        let oversized = Data("CONNECT a:1 HTTP/1.1\r\nX: ".utf8) + Data(repeating: 0x61, count: ProxyHandshake.maxHttpHeaderBytes)
        reject("超限头部拒绝", ProxyHandshake.httpConnect(oversized), .headerTooLarge(oversized.count))

        // 应答字节。
        check("SOCKS5 方法应答字节", ProxyHandshake.socks5AcceptMethodReply() == Data([0x05, 0x00]))
        check("SOCKS5 失败应答字节", ProxyHandshake.socks5FailureReply() == Data([0x05, 0x01, 0x00, 0x01, 0, 0, 0, 0, 0, 0]))
        check("HTTP 成功应答文本", String(decoding: ProxyHandshake.httpSuccessReply(), as: UTF8.self)
              == "HTTP/1.1 200 Connection established\r\n\r\n")
        check("HTTP 拒绝应答文本", String(decoding: ProxyHandshake.httpFailureReply(), as: UTF8.self)
              == "HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n")

        if failed > 0 { exit(1) }
        print("PASS: proxy handshake socks5 and http connect (\(passed) checks)")
    }
}
