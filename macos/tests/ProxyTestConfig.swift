import Foundation

/// 独立测试件仅使用合成回环配置，不接触用户偏好和钥匙串。
struct AppSettings {
    static let shared = AppSettings()
    var location: Endpoint? { Endpoint() }
    struct Endpoint {
        let host = "127.0.0.1"
        let port = UInt16(CommandLine.arguments[1])!
        let tls = false
        let relayPath = "/tunnel"
    }
}
