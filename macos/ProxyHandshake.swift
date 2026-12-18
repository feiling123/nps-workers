import Foundation

/// 代理握手解析失败原因；错误自带中文说明。
/// 握手只决定“是否允许建立隧道、目标是什么”，不接触网络。
enum ProxyHandshakeError: Error, Equatable, LocalizedError {
    /// SOCKS5 版本号不是 5
    case badVersion(Int)
    /// 客户端方法列表不含 0x00（无鉴权，仅本机回环使用）
    case noAcceptableMethod
    /// 仅支持 CONNECT 命令
    case commandNotSupported(Int)
    /// 不支持的地址类型
    case addressTypeNotSupported(Int)
    /// 目标主机为空
    case emptyHost
    /// 目标端口非法
    case badPort(String)
    /// 报文结构非法
    case malformed
    /// HTTP 方法不是 CONNECT
    case notConnectMethod(String)
    /// 报文超过大小上限
    case headerTooLarge(Int)
    /// R12J：代理认证失败（用户名或密码不符）
    case proxyUnauthorized

    var errorDescription: String? {
        switch self {
        case .badVersion(let version):
            return "握手错误：SOCKS 版本应为 5，实际 \(version)。"
        case .noAcceptableMethod:
            return "握手错误：客户端未提供无鉴权方法（0x00）。"
        case .commandNotSupported(let command):
            return "握手错误：仅支持 CONNECT 命令，收到 \(command)。"
        case .addressTypeNotSupported(let type):
            return "握手错误：不支持的地址类型 \(type)。"
        case .emptyHost:
            return "握手错误：目标主机为空。"
        case .badPort(let port):
            return "握手错误：目标端口非法（\(port)）。"
        case .malformed:
            return "握手错误：报文结构非法。"
        case .notConnectMethod(let method):
            return "握手错误：HTTP 隧道仅支持 CONNECT，收到 \(method)。"
        case .headerTooLarge(let bytes):
            return "握手错误：握手报文 \(bytes) 字节，超过上限。"
        case .proxyUnauthorized:
            return "握手错误：代理认证失败（用户名或密码不符）。"
        }
    }
}

/// 代理入口握手核心（纯 Foundation，无网络、无 UI）：解析本机 SOCKS5 与
/// HTTP CONNECT 握手报文，产出隧道目标与应答字节。监听仅面向 127.0.0.1，
/// 鉴权边界即本机回环；业务转发由上层流映射完成。入参可以是完整缓冲，
/// 也可以是从任意偏移切出的 Data 切片（内部统一转为 0 基字节序列）。
enum ProxyHandshake {
    /// 隧道目标：仅 TCP CONNECT。
    enum Target: Equatable {
        case tcp(host: String, port: Int)
    }

    /// 解析结论：consumed 为本条报文消耗的字节数，便于上层切分连发数据。
    enum Verdict: Equatable {
        /// 数据不完整，需要继续读取
        case needMore
        /// SOCKS5 问候通过（选择方法 0x00）
        case greetingAccepted(consumed: Int)
        /// R12J：SOCKS5 问候选中用户名/密码方法（0x02，要求子协商）
        case greetingUserPassword(consumed: Int)
        /// 得到隧道目标
        case connect(target: Target, consumed: Int)
        /// R12N：绝对 URI 普通请求（浏览器对 http:// 站点的代理行为）。
        /// head 为改写后的首字节（源形式请求行 + 剩余头，已剥离逐跳 Proxy 头）。
        case forwarded(target: Target, head: Data, consumed: Int)
        /// 拒绝并说明原因
        case rejected(ProxyHandshakeError)
    }

    /// SOCKS5 报文（问候 + 请求）合计不会超过 263 字节。
    static let maxSocksBytes = 512
    /// HTTP CONNECT 握手头部上限。
    static let maxHttpHeaderBytes = 8 * 1024

    /// SOCKS5 问候：VER NMETHODS METHODS…。无凭据要求时接受包含 0x00 的
    /// 方法表并选择 0x00（现状）；R12J：requiresUserPassword 时要求方法表
    /// 含 0x02 并选择之（仅提供 0x00 的客户端被拒）。
    static func socksGreeting(_ data: Data, requiresUserPassword: Bool = false) -> Verdict {
        let bytes = Array(data)
        guard bytes.count <= maxSocksBytes else { return .rejected(.headerTooLarge(bytes.count)) }
        guard bytes.count >= 2 else { return .needMore }
        guard bytes[0] == 0x05 else { return .rejected(.badVersion(Int(bytes[0]))) }
        let methodCount = Int(bytes[1])
        guard bytes.count >= 2 + methodCount else { return .needMore }
        let methods = bytes[2..<(2 + methodCount)]
        if requiresUserPassword {
            guard methods.contains(0x02) else { return .rejected(.noAcceptableMethod) }
            return .greetingUserPassword(consumed: 2 + methodCount)
        }
        guard methods.contains(0x00) else { return .rejected(.noAcceptableMethod) }
        return .greetingAccepted(consumed: 2 + methodCount)
    }

    /// SOCKS5 请求：VER CMD RSV ATYP ADDR PORT，仅支持 CONNECT。
    /// 地址类型支持 IPv4、域名与 IPv6（IPv6 输出未压缩的全写形式）。
    static func socksRequest(_ data: Data) -> Verdict {
        let bytes = Array(data)
        guard bytes.count <= maxSocksBytes else { return .rejected(.headerTooLarge(bytes.count)) }
        guard bytes.count >= 1 else { return .needMore }
        guard bytes[0] == 0x05 else { return .rejected(.badVersion(Int(bytes[0]))) }
        guard bytes.count >= 4 else { return .needMore }
        let command = bytes[1]
        guard bytes[2] == 0x00 else { return .rejected(.malformed) }
        let addressType = bytes[3]
        let hostLength: Int
        switch addressType {
        case 0x01: hostLength = 4
        case 0x03:
            guard bytes.count >= 5 else { return .needMore }
            hostLength = Int(bytes[4])
        case 0x04: hostLength = 16
        default: return .rejected(.addressTypeNotSupported(Int(addressType)))
        }
        let hostStart = 4 + (addressType == 0x03 ? 1 : 0)
        let needed = hostStart + hostLength + 2
        guard bytes.count >= needed else { return .needMore }
        let hostBytes = Array(bytes[hostStart..<(hostStart + hostLength)])
        let host: String
        switch addressType {
        case 0x01:
            host = hostBytes.map { String($0) }.joined(separator: ".")
        case 0x03:
            guard hostLength > 0, hostBytes.allSatisfy({ (0x21...0x7E).contains($0) }) else {
                return hostLength == 0 ? .rejected(.emptyHost) : .rejected(.malformed)
            }
            host = String(decoding: hostBytes, as: UTF8.self)
        default:
            host = stride(from: 0, to: 16, by: 2).map { offset in
                String(UInt16(hostBytes[offset]) << 8 | UInt16(hostBytes[offset + 1]), radix: 16)
            }.joined(separator: ":")
        }
        let port = Int(bytes[needed - 2]) << 8 | Int(bytes[needed - 1])
        guard command == 0x01 else { return .rejected(.commandNotSupported(Int(command))) }
        return .connect(target: .tcp(host: host, port: port), consumed: needed)
    }

    /// HTTP CONNECT：CONNECT 权限形式 HTTP/1.1 …头…，端口缺省 443，
    /// IPv6 必须使用方括号形式。
    static func httpConnect(_ data: Data) -> Verdict {
        let bytes = Array(data)
        guard bytes.count <= maxHttpHeaderBytes else { return .rejected(.headerTooLarge(bytes.count)) }
        guard let terminator = firstCRLFCRLF(in: bytes) else { return .needMore }
        let head = String(decoding: bytes[0..<terminator], as: UTF8.self)
        guard let firstLineEnd = head.firstIndex(of: "\r\n") else { return .rejected(.malformed) }
        let line = String(head[..<firstLineEnd])
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 3 else { return .rejected(.malformed) }
        let method = String(parts[0])
        guard method == "CONNECT" else { return .rejected(.notConnectMethod(method)) }
        guard parts[2] == "HTTP/1.1" else { return .rejected(.malformed) }
        let authority = String(parts[1])
        let host: String
        let portText: String
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { return .rejected(.malformed) }
            host = String(authority[authority.index(after: authority.startIndex)..<close])
            let remainder = String(authority[authority.index(after: close)...])
            if remainder.isEmpty { portText = "443" }
            else if remainder.hasPrefix(":") { portText = String(remainder.dropFirst()) }
            else { return .rejected(.malformed) }
        } else {
            guard !authority.contains("["), !authority.contains("]") else { return .rejected(.malformed) }
            if let separator = authority.firstIndex(of: ":") {
                host = String(authority[..<separator])
                portText = String(authority[authority.index(after: separator)...])
            } else {
                host = authority
                portText = "443"
            }
        }
        guard !host.isEmpty, !host.contains(" ") else { return .rejected(.emptyHost) }
        guard !portText.isEmpty, portText.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return .rejected(.badPort(portText.isEmpty ? "空" : portText))
        }
        let port = Int(portText) ?? 0
        guard (1...65535).contains(port) else { return .rejected(.badPort(portText)) }
        return .connect(target: .tcp(host: host, port: port), consumed: terminator)
    }

    // MARK: R12N：绝对 URI 形式的普通 HTTP 请求

    /// 解析 `GET http://host[:port]/path HTTP/1.1` 形式的绝对 URI 请求：
    /// 提取目标（端口缺省 80），把请求行改写为源形式，并从转发的头里剥
    /// 离逐跳 Proxy 头（Proxy-Authorization/Proxy-Connection/
    /// Proxy-Authenticate）。鉴权校验复用 basicAuthorizationMismatch
    /// （原始头块在校验时仍在缓冲区里）。
    static func httpAbsolute(_ data: Data) -> Verdict {
        let bytes = Array(data)
        guard bytes.count <= maxHttpHeaderBytes else { return .rejected(.headerTooLarge(bytes.count)) }
        guard let terminator = firstCRLFCRLF(in: bytes) else { return .needMore }
        let head = String(decoding: bytes[0..<terminator], as: UTF8.self)
        guard let firstLineEnd = head.firstIndex(of: "\r\n") else { return .rejected(.malformed) }
        let line = String(head[..<firstLineEnd])
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 3 else { return .rejected(.malformed) }
        let method = String(parts[0]).uppercased()
        let version = String(parts[2])
        guard version == "HTTP/1.1" || version == "HTTP/1.0" else { return .rejected(.malformed) }
        guard let schemeEnd = parts[1].firstIndex(of: ":"),
              String(parts[1][..<schemeEnd]).lowercased() == "http" else {
            return .rejected(.notConnectMethod(method))
        }
        let afterScheme = parts[1].index(after: schemeEnd)
        guard parts[1][afterScheme...].hasPrefix("//") else { return .rejected(.malformed) }
        let uriRest = parts[1][parts[1].index(afterScheme, offsetBy: 2)...]
        let authorityAndPath = String(uriRest)
        guard !authorityAndPath.isEmpty else { return .rejected(.emptyHost) }
        // authority 与 path 分界：第一个 '/'（IPv6 方括号内不含 '/'）；
        // 无斜杠（如 `GET http://a.b HTTP/1.1`）视为根路径。
        let authority: String
        let origin: String
        if let slash = authorityAndPath.firstIndex(of: "/") {
            authority = String(authorityAndPath[..<slash])
            origin = String(authorityAndPath[slash...])
        } else {
            authority = authorityAndPath
            origin = "/"
        }
        guard !authority.isEmpty else { return .rejected(.emptyHost) }
        let host: String
        let portText: String
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { return .rejected(.malformed) }
            host = String(authority[authority.index(after: authority.startIndex)..<close])
            let remainder = String(authority[authority.index(after: close)...])
            if remainder.isEmpty { portText = "80" }
            else if remainder.hasPrefix(":") { portText = String(remainder.dropFirst()) }
            else { return .rejected(.malformed) }
        } else {
            guard !authority.contains("["), !authority.contains("]") else { return .rejected(.malformed) }
            if let separator = authority.firstIndex(of: ":") {
                host = String(authority[..<separator])
                portText = String(authority[authority.index(after: separator)...])
            } else {
                host = authority
                portText = "80"
            }
        }
        guard !host.isEmpty, !host.contains(" ") else { return .rejected(.emptyHost) }
        guard !portText.isEmpty, portText.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return .rejected(.badPort(portText.isEmpty ? "空" : portText))
        }
        let port = Int(portText) ?? 0
        guard (1...65535).contains(port) else { return .rejected(.badPort(portText)) }
        // 改写头：源形式请求行 + 原样保留的非 Proxy 头。
        var filtered = "\(method) \(origin) \(version)\r\n"
        let headerBlock = head[firstLineEnd...]
        for rawLine in headerBlock.split(separator: "\r\n", omittingEmptySubsequences: true) {
            let lower = rawLine.lowercased()
            if lower.hasPrefix("proxy-authorization:") || lower.hasPrefix("proxy-connection:")
                || lower.hasPrefix("proxy-authenticate:") { continue }
            filtered += rawLine + "\r\n"
        }
        filtered += "\r\n"
        return .forwarded(target: .tcp(host: host, port: port), head: Data(filtered.utf8), consumed: terminator)
    }

    // MARK: R12J：RFC1929 用户名/密码子协商

    /// RFC1929 子协商请求解析：VER(0x01) ULEN UNAME PLEN PASSWD。
    enum AuthRequest: Equatable {
        case needMore
        case malformed
        case credentials(user: String, password: String, consumed: Int)
    }

    static func socks5AuthRequest(_ data: Data) -> AuthRequest {
        let bytes = Array(data)
        guard bytes.count <= maxSocksBytes else { return .malformed }
        guard bytes.count >= 2 else { return .needMore }
        guard bytes[0] == 0x01 else { return .malformed }
        let userLength = Int(bytes[1])
        guard bytes.count >= 2 + userLength + 1 else { return .needMore }
        let user = String(decoding: bytes[2..<(2 + userLength)], as: UTF8.self)
        let passStart = 2 + userLength
        guard bytes.count >= passStart + 1 else { return .needMore }
        let passwordLength = Int(bytes[passStart])
        guard bytes.count >= passStart + 1 + passwordLength else { return .needMore }
        let password = String(decoding: bytes[(passStart + 1)..<(passStart + 1 + passwordLength)], as: UTF8.self)
        return .credentials(user: user, password: password, consumed: passStart + 1 + passwordLength)
    }

    /// 校验 CONNECT 头部中的 Proxy-Authorization: Basic（常时比较）。
    /// 返回 true 表示缺失或不匹配（应回 407）。
    static func basicAuthorizationMismatch(_ head: Data, user: String, password: String) -> Bool {
        let text = String(decoding: head, as: UTF8.self)
        var provided: String?
        for line in text.components(separatedBy: "\r\n") {
            guard let separator = line.firstIndex(of: ":") else { continue }
            guard String(line[..<separator]).lowercased().trimmingCharacters(in: .whitespaces)
                    == "proxy-authorization" else { continue }
            provided = String(line[line.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
        }
        guard let value = provided, value.lowercased().hasPrefix("basic ") else { return true }
        let encoded = String(value.dropFirst(6)).trimmingCharacters(in: .whitespaces)
        guard let decoded = Data(base64Encoded: encoded) else { return true }
        return !constantTimeEqual(decoded, Data("\(user):\(password)".utf8))
    }

    /// 常时比较（长度不同也保持固定时间量级）。
    static func constantTimeEqual(_ left: Data, _ right: Data) -> Bool {
        let count = max(left.count, right.count)
        var difference: UInt8 = left.count == right.count ? 0 : 1
        for index in 0..<count {
            let a = index < left.count ? left[left.startIndex + index] : 0
            let b = index < right.count ? right[right.startIndex + index] : 0
            difference |= a ^ b
        }
        return difference == 0
    }

    // MARK: 应答构造

    /// SOCKS5 方法选择：0x00 无鉴权。
    static func socks5AcceptMethodReply() -> Data { Data([0x05, 0x00]) }

    /// SOCKS5 无可接受方法时应答 0xFF 并断开。
    static func socks5MethodRejectReply() -> Data { Data([0x05, 0xFF]) }

    /// R12J：SOCKS5 选中用户名/密码方法（0x02）。
    static func socks5AcceptAuthMethodReply() -> Data { Data([0x05, 0x02]) }

    /// R12J：RFC1929 校验成功应答。
    static func socks5AuthSuccessReply() -> Data { Data([0x01, 0x00]) }

    /// R12J：RFC1929 校验失败应答（发送后断开）。
    static func socks5AuthFailureReply() -> Data { Data([0x01, 0x01]) }

    /// SOCKS5 CONNECT 成功应答（绑定地址 0.0.0.0:0）。
    static func socks5SuccessReply() -> Data {
        Data([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
    }

    /// SOCKS5 CONNECT 失败应答（一般性失败，绑定地址 0.0.0.0:0）。
    static func socks5FailureReply() -> Data {
        Data([0x05, 0x01, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
    }

    /// HTTP 隧道建立成功应答。
    static func httpSuccessReply() -> Data {
        Data("HTTP/1.1 200 Connection established\r\n\r\n".utf8)
    }

    /// HTTP 隧道拒绝应答。
    static func httpFailureReply() -> Data {
        Data("HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n".utf8)
    }

    /// R12J：HTTP 代理认证要求（407）。
    static func httpAuthRequiredReply() -> Data {
        Data("HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=\"nps\"\r\nContent-Length: 0\r\n\r\n".utf8)
    }

    /// 返回首个 "\r\n\r\n" 结束位置（不含），未找到返回 nil。
    private static func firstCRLFCRLF(in bytes: [UInt8]) -> Int? {
        guard bytes.count >= 4 else { return nil }
        for index in 0...(bytes.count - 4) {
            if bytes[index] == 0x0D, bytes[index + 1] == 0x0A,
               bytes[index + 2] == 0x0D, bytes[index + 3] == 0x0A {
                return index + 4
            }
        }
        return nil
    }
}
