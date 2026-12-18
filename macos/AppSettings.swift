import AppKit
import CryptoKit

enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

struct PreferenceError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// 使用同一个 Worker 的两个路径，确保更换服务时管理和中继同步切换。
struct WorkerLocation: Equatable {
    let host: String
    let port: UInt16
    let tls: Bool
    let adminPath: String
    let relayPath: String

    var origin: String {
        let authority = host == "::1" ? "[::1]" : host
        let suffix = port == (tls ? 443 : 80) ? "" : ":\(port)"
        return (tls ? "https://" : "http://") + authority + suffix
    }

    init(address: String, admin: String, relay: String) throws {
        let invalid = PreferenceError("请填写有效的 Worker 域名或 HTTPS 地址。路径请填在下方。")
        let raw = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = raw.contains("://") ? raw : "https://" + raw
        guard !raw.isEmpty, text.utf8.allSatisfy({ (33...126).contains($0) }),
              !text.contains("%"), !text.contains("\\"),
              let url = URLComponents(string: text),
              let scheme = url.scheme?.lowercased(), ["https","http"].contains(scheme),
              let hostname = url.host?.lowercased(), !hostname.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil, url.query == nil,
              url.path == "" || url.path == "/", hostname.count <= 253 else { throw invalid }
        host = hostname == "[::1]" ? "::1" : hostname
        let labels = host.components(separatedBy: ".")
        if host != "::1" {
            guard labels.allSatisfy({ label in
                label.range(of: "^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", options: .regularExpression) != nil
            }) else { throw invalid }
            if host.allSatisfy({ $0.isNumber || $0 == "." }) {
                guard labels.count == 4, labels.allSatisfy({ UInt8($0).map(String.init) == $0 }) else { throw invalid }
            }
        }
        tls = scheme == "https"
        guard tls || ["127.0.0.1","localhost","::1"].contains(host) else {
            throw PreferenceError("远程 Worker 必须使用 HTTPS。")
        }
        guard !raw.hasSuffix(":"), !raw.hasSuffix(":/"),
              let port = UInt16(exactly: url.port ?? (tls ? 443 : 80)), port > 0 else { throw invalid }
        self.port = port
        adminPath = try Self.path(admin, fallback: "/admin")
        relayPath = try Self.path(relay, fallback: "/relay")
        let a = adminPath, b = relayPath
        guard a != b, !a.hasPrefix(b + "/"), !b.hasPrefix(a + "/") else {
            throw PreferenceError("管理路径和中继路径不能相同或互相包含。")
        }
    }

    private static func path(_ input: String, fallback: String) throws -> String {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return fallback }
        if !value.hasPrefix("/") { value = "/" + value }
        while value.hasSuffix("/") { value.removeLast() }
        guard value.count <= 64,
              value.range(of: "^(/[A-Za-z0-9_-]{1,32}){1,4}$", options: .regularExpression) != nil else {
            throw PreferenceError("路径限 1 到 4 段，只能使用字母、数字、下划线和短横线。")
        }
        for reserved in ["/register", "/internal"] where value == reserved || value.hasPrefix(reserved + "/") {
            throw PreferenceError("路径与 Worker 保留的注册或内部接口冲突。")
        }
        return value
    }

    var identity: String {
        let fields = [origin, adminPath, relayPath].joined(separator: "\n")
        return SHA256.hash(data: Data(fields.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let defaults: UserDefaults
    private let vault: DeviceKeyStoring
    private static let storage = "management.preferences.v1"
    private static let account = "startup"
    private struct Saved: Codable {
        let theme: String
        let origin: String
        let admin: String
        let relay: String
        let automatic: Bool
        let firstService: String?
    }
    // 首个服务沿用旧版设备钥匙串，后续服务按地址与路径隔离同名记录。
    private var firstService: String?
    var deviceKeyService: String {
        let base = "nps-workers.device-key"
        guard let location, location.identity != firstService else { return base }
        return base + "." + location.identity
    }

    @Published private(set) var location: WorkerLocation?
    @Published private(set) var theme = AppTheme.system
    @Published private(set) var automatic = false

    init(defaults: UserDefaults = .standard,
         vault: DeviceKeyStoring = KeychainDeviceKeyStore(service: "nps-workers.management-login")) {
        self.defaults = defaults
        self.vault = vault
        guard let data = defaults.data(forKey: Self.storage),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        firstService = saved.firstService
        theme = AppTheme(rawValue: saved.theme) ?? .system
        location = try? WorkerLocation(address: saved.origin, admin: saved.admin, relay: saved.relay)
        automatic = saved.automatic && location != nil
    }

    // 地址或路径发生变化时，即使偏好设置在应用外被编辑也不能复用管理员密钥。
    func savedToken() -> String? {
        guard automatic, let location, let record = vault.load(record: Self.account),
              record.hasPrefix(location.identity + ":") else { return nil }
        return String(record.dropFirst(location.identity.count + 1))
    }

    func save(location next: WorkerLocation?, theme: AppTheme, automatic: Bool, token: String) throws {
        let remember = automatic && next != nil
        let saved = Saved(theme: theme.rawValue, origin: next?.origin ?? "",
                          admin: next?.adminPath ?? "", relay: next?.relayPath ?? "", automatic: remember,
                          firstService: firstService ?? next?.identity)
        let data = try JSONEncoder().encode(saved)
        if remember, let next {
            if token.isEmpty {
                guard location == next, self.automatic else {
                    throw PreferenceError("请填写管理员密钥，或关闭启动时自动连接。")
                }
            } else {
                guard (32...128).contains(token.utf8.count), token.utf8.allSatisfy({ (33...126).contains($0) }) else {
                    throw PreferenceError("管理员密钥须为 32 至 128 个可见 ASCII 字符，不含空格。")
                }
                guard vault.save(key: next.identity + ":" + token, record: Self.account) else {
                    throw PreferenceError("无法写入登录钥匙串，设置未保存。")
                }
            }
        } else if self.automatic {
            guard vault.delete(record: Self.account) else {
                throw PreferenceError("无法移除登录钥匙串中的密钥，设置未保存。")
            }
        }
        defaults.set(data, forKey: Self.storage)
        firstService = saved.firstService
        self.location = next
        self.theme = theme
        self.automatic = remember
    }
}
