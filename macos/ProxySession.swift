import Foundation

/// 代理会话状态机（纯逻辑，不持有 socket）：识别 SOCKS5 与 HTTP
/// CONNECT，驱动握手并进入字节转发阶段。网络层喂入客户端字节，
/// 按返回的步骤顺序执行；拒绝后回话终结，需断开连接。
/// 协议解析全部复用 ProxyHandshake；本类不联网、不持久化。
final class ProxySession {
    /// 每次输入后网络层需执行的动作，按序执行。
    enum Step: Equatable {
        /// 写给客户端的字节
        case write(Data)
        /// 请求建立隧道（网络层负责连接后端并启动回程转发）
        case connect(target: ProxyHandshake.Target)
        /// 转发阶段的客户端数据（写给隧道后端）
        case relay(Data)
        /// 拒绝：前置的 write 步骤发完后必须断开
        case rejected(ProxyHandshakeError)
    }

    /// 会话阶段：detect → socksGreeting → socksRequest → relay，
    /// 或 detect → httpHead → relay；R12J：凭据要求下 SOCKS5 在问候与
    /// 请求之间插入 RFC1929 子协商（socksAuth）。
    enum Phase: Equatable {
        case detect, socksGreeting, socksAuth, socksRequest, httpHead, relay
    }

    private(set) var phase: Phase = .detect
    private var buffer = Data()
    /// R12J：可选代理凭据；nil = 无鉴权（行为与现状完全一致）。
    private let credentials: (user: String, password: String)?

    init(credentials: (user: String, password: String)? = nil) {
        self.credentials = credentials
    }

    /// 喂入一段客户端字节，返回需执行的动作序列。
    /// relay 阶段的输入直接透传，不再缓存。
    func ingest(_ chunk: Data) -> [Step] {
        if phase == .relay {
            guard !chunk.isEmpty else { return [] }
            return [.relay(chunk)]
        }
        buffer += chunk
        var steps: [Step] = []
        while true {
            switch phase {
            case .detect:
                guard let first = buffer.first else { return steps }
                phase = first == 0x05 ? .socksGreeting : .httpHead
            case .socksGreeting:
                switch ProxyHandshake.socksGreeting(buffer, requiresUserPassword: credentials != nil) {
                case .needMore:
                    return steps
                case .greetingAccepted(let consumed):
                    buffer.removeFirst(consumed)
                    steps.append(.write(ProxyHandshake.socks5AcceptMethodReply()))
                    phase = .socksRequest
                case .greetingUserPassword(let consumed):
                    buffer.removeFirst(consumed)
                    steps.append(.write(ProxyHandshake.socks5AcceptAuthMethodReply()))
                    phase = .socksAuth
                case .rejected(let error):
                    steps.append(.write(ProxyHandshake.socks5MethodRejectReply()))
                    steps.append(.rejected(error))
                    return steps
                case .connect, .forwarded:
                    steps.append(.rejected(.malformed))
                    return steps
                }
            case .socksAuth:
                switch ProxyHandshake.socks5AuthRequest(buffer) {
                case .needMore:
                    return steps
                case .malformed:
                    steps.append(.write(ProxyHandshake.socks5AuthFailureReply()))
                    steps.append(.rejected(.malformed))
                    return steps
                case .credentials(let user, let password, let consumed):
                    buffer.removeFirst(consumed)
                    guard let expected = credentials,
                          ProxyHandshake.constantTimeEqual(Data(user.utf8), Data(expected.user.utf8)),
                          ProxyHandshake.constantTimeEqual(Data(password.utf8), Data(expected.password.utf8)) else {
                        steps.append(.write(ProxyHandshake.socks5AuthFailureReply()))
                        steps.append(.rejected(.proxyUnauthorized))
                        return steps
                    }
                    steps.append(.write(ProxyHandshake.socks5AuthSuccessReply()))
                    phase = .socksRequest
                }
            case .socksRequest:
                switch ProxyHandshake.socksRequest(buffer) {
                case .needMore:
                    return steps
                case .connect(let target, let consumed):
                    buffer.removeFirst(consumed)
                    steps.append(.connect(target: target))
                    steps.append(.write(ProxyHandshake.socks5SuccessReply()))
                    phase = .relay
                    if !buffer.isEmpty {
                        steps.append(.relay(buffer))
                        buffer.removeAll()
                    }
                case .rejected(let error):
                    steps.append(.write(ProxyHandshake.socks5FailureReply()))
                    steps.append(.rejected(error))
                    return steps
                case .greetingAccepted, .greetingUserPassword, .forwarded:
                    steps.append(.rejected(.malformed))
                    return steps
                }
            case .httpHead:
                switch ProxyHandshake.httpConnect(buffer) {
                case .needMore:
                    return steps
                case .connect(let target, let consumed):
                    // R12J：配置凭据时校验 Proxy-Authorization: Basic，失败回 407。
                    if let expected = credentials,
                       ProxyHandshake.basicAuthorizationMismatch(buffer.subdata(in: 0..<consumed),
                                                                 user: expected.user, password: expected.password) {
                        buffer.removeFirst(consumed)
                        steps.append(.write(ProxyHandshake.httpAuthRequiredReply()))
                        steps.append(.rejected(.proxyUnauthorized))
                        return steps
                    }
                    buffer.removeFirst(consumed)
                    steps.append(.connect(target: target))
                    steps.append(.write(ProxyHandshake.httpSuccessReply()))
                    phase = .relay
                    if !buffer.isEmpty {
                        steps.append(.relay(buffer))
                        buffer.removeAll()
                    }
                case .rejected(.notConnectMethod):
                    // R12N：非 CONNECT 的绝对 URI 请求（浏览器对 http:// 站点的
                    // 行为）——改写为源形式后直接经隧道转发，无握手应答。
                    switch ProxyHandshake.httpAbsolute(buffer) {
                    case .needMore:
                        return steps
                    case .forwarded(let target, let head, let consumed):
                        if let expected = credentials,
                           ProxyHandshake.basicAuthorizationMismatch(buffer.subdata(in: 0..<consumed),
                                                                     user: expected.user, password: expected.password) {
                            buffer.removeFirst(consumed)
                            steps.append(.write(ProxyHandshake.httpAuthRequiredReply()))
                            steps.append(.rejected(.proxyUnauthorized))
                            return steps
                        }
                        buffer.removeFirst(consumed)
                        steps.append(.connect(target: target))
                        steps.append(.relay(head))
                        phase = .relay
                        if !buffer.isEmpty {
                            steps.append(.relay(buffer))
                            buffer.removeAll()
                        }
                    case .rejected(let error):
                        steps.append(.write(ProxyHandshake.httpFailureReply()))
                        steps.append(.rejected(error))
                        return steps
                    case .connect, .greetingAccepted, .greetingUserPassword:
                        steps.append(.rejected(.malformed))
                        return steps
                    }
                case .rejected(let error):
                    steps.append(.write(ProxyHandshake.httpFailureReply()))
                    steps.append(.rejected(error))
                    return steps
                case .greetingAccepted, .greetingUserPassword, .forwarded:
                    steps.append(.rejected(.malformed))
                    return steps
                }
            case .relay:
                if !buffer.isEmpty {
                    steps.append(.relay(buffer))
                    buffer.removeAll()
                }
                return steps
            }
        }
    }
}
