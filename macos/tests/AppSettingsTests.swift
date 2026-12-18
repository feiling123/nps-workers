import Foundation

@main @MainActor
struct AppSettingsTests {
    static func main() throws {
        let suite = "nps.settings.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = MemoryDeviceKeyStore()
        func reopen() -> AppSettings { AppSettings(defaults: defaults, vault: vault) }
        let initial = reopen()
        precondition(initial.location == nil && initial.theme == .system && !initial.automatic)
        try initial.save(location: nil, theme: .light, automatic: true, token: "")
        precondition(reopen().theme == .light && !reopen().automatic)
        let first = try WorkerLocation(address: " Test.invalid/ ", admin: "owner/", relay: "")
        precondition(first.origin == "https://test.invalid" && first.adminPath == "/owner" && first.relayPath == "/relay")
        let local = try WorkerLocation(address: "http://[::1]:8888", admin: "", relay: "api/ws/")
        precondition(!local.tls && local.origin == "http://[::1]:8888" && local.relayPath == "/api/ws")
        for addr in ["", "http://test.invalid", "https://name:password@test.invalid", "test.invalid/path",
                     "test.invalid:65536", "test.invalid:0", "test.invalid?token=test", "test.invalid#hash"] {
            precondition((try? WorkerLocation(address: addr, admin: "", relay: "")) == nil)
        }
        for path in ["/", "//other", "/a/../b", "/admin", "/admin/sub", "/internal", "/register/x", "/a/b/c/d/e", "/a?q", "/%2f"] {
            precondition((try? WorkerLocation(address: "test.invalid", admin: "/admin", relay: path)) == nil)
        }
        let token = String(repeating: "abc", count: 16)
        try initial.save(location: first, theme: .dark, automatic: true, token: token)
        let saved = reopen()
        precondition(saved.automatic && saved.location == first && saved.theme == .dark && saved.savedToken() == token)
        let data = defaults.data(forKey: "management.preferences.v1")!
        precondition(data.range(of: Data(token.utf8)) == nil)
        let originalService = saved.deviceKeyService
        let changed = try WorkerLocation(address: "test.invalid", admin: "owner2", relay: "")
        for bad in ["", "short", token + " "] {
            do {
                try saved.save(location: changed, theme: .light, automatic: true, token: bad)
                fatalError("changed service accepted missing or invalid token")
            } catch is PreferenceError {}
            precondition(reopen().location == first && saved.savedToken() == token)
        }
        try saved.save(location: changed, theme: .light, automatic: true, token: token + "2")
        precondition(reopen().deviceKeyService != originalService && reopen().savedToken() == token + "2")
        defaults.set(data, forKey: "management.preferences.v1")
        precondition(reopen().savedToken() == nil)
        try saved.save(location: first, theme: .system, automatic: false, token: "")
        precondition(!reopen().automatic && vault.load(record: "startup") == nil)
        precondition(reopen().deviceKeyService == originalService)
        print("PASS: preferences, endpoint validation, service isolation and credential removal")
    }
}
