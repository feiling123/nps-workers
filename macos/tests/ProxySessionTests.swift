import Foundation

/// ProxySession 状态机纯逻辑测试。编译仅需要本文件、macos/ProxySession.swift
/// 与 macos/ProxyHandshake.swift。不接触网络。
@main
struct ProxySessionTests {
    static func main() {
        var passed = 0
        var failed = 0

        func check(_ label: String, _ condition: @autoclosure () -> Bool) {
            if condition() { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
        }

        func data(_ bytes: [UInt8]) -> Data { Data(bytes) }

        // 协议识别与分阶段喂入。
        let session = ProxySession()
        check("单字节识别 SOCKS5 等待", session.ingest(data([0x05])) == [] && session.phase == .socksGreeting)
        let greetingSteps = session.ingest(data([0x01, 0x00]))
        check("问候分块到达后接受", greetingSteps == [.write(data([0x05, 0x00]))] && session.phase == .socksRequest)

        // 请求与负载数据一次到达（连发切分）。
        let request = data([0x05, 0x01, 0x00, 0x01, 1, 2, 3, 4, 0x00, 0x50]) + Data("hello".utf8)
        let steps = session.ingest(request)
        check("SOCKS5 连发四步产出", steps == [
            .connect(target: .tcp(host: "1.2.3.4", port: 80)),
            .write(data([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0])),
            .relay(Data("hello".utf8))
        ] && session.phase == .relay)
        check("转发阶段直接透传", session.ingest(Data("more".utf8)) == [.relay(Data("more".utf8))])

        // HTTP CONNECT 一次到达并带首段数据。
        let httpSession = ProxySession()
        let httpHead = Data("CONNECT example.com:443 HTTP/1.1\r\n\r\n".utf8) + Data("body".utf8)
        check("HTTP 连发三步产出", httpSession.ingest(httpHead) == [
            .connect(target: .tcp(host: "example.com", port: 443)),
            .write(ProxyHandshake.httpSuccessReply()),
            .relay(Data("body".utf8))
        ])

        // 拒绝路径：先写失败应答，再返回拒绝并终结。
        let getSesson = ProxySession()
        check("HTTP 非 CONNECT 拒绝", getSesson.ingest(Data("GET / HTTP/1.1\r\n\r\n".utf8)) == [
            .write(ProxyHandshake.httpFailureReply()),
            .rejected(.notConnectMethod("GET"))
        ])
        let noAuthSession = ProxySession()
        check("SOCKS5 无可接受方法拒绝", noAuthSession.ingest(data([0x05, 0x01, 0x02])) == [
            .write(data([0x05, 0xFF])),
            .rejected(.noAcceptableMethod)
        ])
        let bindSession = ProxySession()
        _ = bindSession.ingest(data([0x05, 0x01, 0x00]))
        check("SOCKS5 BIND 命令拒绝", bindSession.ingest(data([0x05, 0x02, 0x00, 0x01, 1, 2, 3, 4, 0, 80])) == [
            .write(data([0x05, 0x01, 0x00, 0x01, 0, 0, 0, 0, 0, 0])),
            .rejected(.commandNotSupported(2))
        ])

        // 不完整报文等待。
        let partialSession = ProxySession()
        _ = partialSession.ingest(data([0x05, 0x01, 0x00]))
        check("域名请求不完整等待", partialSession.ingest(data([0x05, 0x01, 0x00, 0x03, 0x07])) == [])
        let emptySession = ProxySession()
        check("空输入无动作", emptySession.ingest(Data()) == [] && emptySession.phase == .detect)

        if failed > 0 { exit(1) }
        print("PASS: proxy session state machine (\(passed) checks)")
    }
}
