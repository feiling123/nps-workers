import Foundation

/// 仅供针对临时 Miniflare 和本机回环的代理测试使用。
enum RelayConfig {
    static let wsHost = "127.0.0.1"
    static let wsPort = UInt16(CommandLine.arguments[1])!
    static let wsTLS = false
    static let wsPath = "/tunnel"
}
