import SwiftUI

@MainActor
private final class SettingsDraft: ObservableObject {
    @Published var theme: AppTheme
    @Published var address: String
    @Published var admin: String
    @Published var relay: String
    @Published var automatic: Bool
    @Published var token = ""
    @Published var error = ""

    init(_ settings: AppSettings) {
        theme = settings.theme
        address = settings.location?.origin ?? ""
        admin = settings.location?.adminPath ?? "/admin"
        relay = settings.location?.relayPath ?? "/relay"
        automatic = settings.location == nil || settings.automatic
    }
}

@MainActor
struct SettingsWindow: View {
    @ObservedObject var model: AdminWindow
    @Environment(\.dismiss) private var dismiss
    @StateObject private var draft: SettingsDraft

    init(model: AdminWindow) {
        self.model = model
        _draft = StateObject(wrappedValue: SettingsDraft(model.preferences))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("设置", systemImage: "gearshape").font(.title2.weight(.semibold))
            row("外观") {
                Picker("外观", selection: $draft.theme) {
                    ForEach(AppTheme.allCases) { theme in Text(theme.title).tag(theme) }
                }
                .labelsHidden().pickerStyle(.segmented)
                .onChange(of: draft.theme) { $0.apply() }
            }
            Divider()
            Text("Cloudflare Worker").font(.headline)
            row("服务地址") {
                TextField("Worker 域名或 HTTPS 地址", text: $draft.address)
                    .accessibilityLabel("服务地址")
            }
            row("管理路径") {
                TextField("/admin", text: $draft.admin).accessibilityLabel("管理路径")
            }
            row("中继路径") {
                TextField("/relay", text: $draft.relay).accessibilityLabel("中继路径")
            }
            Divider()
            Toggle("启动应用时自动连接管理端", isOn: $draft.automatic)
                .toggleStyle(.switch)
                .onChange(of: draft.automatic) { if !$0 { draft.token = "" } }
            if draft.automatic {
                row("管理员密钥") {
                    SecureField(model.preferences.automatic ? "留空保留当前服务的密钥" : "输入管理员密钥", text: $draft.token)
                        .accessibilityLabel("管理员密钥")
                }
            }
            Text(draft.automatic ? "密钥保存在这台 Mac 的登录钥匙串中。启动时只连接管理端。" :
                    "保存后移除已记住的管理员密钥。下次连接需手动输入。")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !draft.error.isEmpty {
                Label(draft.error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(24)
        .frame(width: 496)
        .background(Color(nsColor: .windowBackgroundColor))
        .onDisappear { draft.token = ""; model.preferences.theme.apply() }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(title).foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
            content()
        }
    }

    private func save() {
        do {
            let location: WorkerLocation?
            if draft.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard model.preferences.location == nil, draft.token.isEmpty else {
                    throw PreferenceError("请填写 Worker 服务地址。")
                }
                location = nil
            } else {
                location = try WorkerLocation(address: draft.address, admin: draft.admin, relay: draft.relay)
            }
            try model.savePreferences(location: location, theme: draft.theme, automatic: draft.automatic, token: draft.token)
            dismiss()
        } catch {
            draft.error = error.localizedDescription
        }
    }
}
