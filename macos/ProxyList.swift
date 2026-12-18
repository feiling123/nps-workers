import Foundation
import Combine

/// 一个窗口内的本机映射。设备密钥仅由各自的控制器在内存中持有。
/// R12I：默认空列表（空态引导在视图层）；主窗口代理页与 ⌘P 窗口
/// 经 shared 共享同一实例。
@MainActor
final class ProxyList: ObservableObject {
    /// R12I：主窗口「本机代理」页与 ⌘P 窗口共享的同一列表实例。
    static let shared = ProxyList()

    @Published private(set) var items: [ProxyController] = []
    @Published var selectedID: UUID?
    private var observers: [UUID: AnyCancellable] = [:]
    private var serial = 0

    /// R12I：不再预置三台，按需 add()。
    init() {}

    var selected: ProxyController? { items.first { $0.id == selectedID } }
    var runningCount: Int { items.filter(\.running).count }
    var canAdd: Bool { items.count < 30 }

    func add() {
        guard canAdd else { return }
        let used = Set(items.compactMap(\.requestedPort))
        guard let port = (UInt16(1080)...UInt16.max).first(where: { !used.contains($0) }) else { return }
        let item = ProxyController()
        item.mode = .cloudflare
        item.name = "代理 \(serial + 1)"
        serial += 1
        item.portText = String(port)
        // 侧栏计数和其他映射的冲突提示也需要跟随单台设备的变化。
        observers[item.id] = item.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        items.append(item)
        selectedID = item.id
    }

    func remove(_ item: ProxyController) {
        guard let index = items.firstIndex(where: { $0 === item }) else { return }
        observers.removeValue(forKey: item.id)
        item.stop()
        item.keyHex = ""
        item.username = ""
        item.password = ""
        items.remove(at: index)
        if selectedID == item.id {
            selectedID = items.isEmpty ? nil : items[min(index, items.count - 1)].id
        }
    }

    func problem(for item: ProxyController) -> String? {
        guard items.contains(where: { $0 === item }) else { return "此代理已移除" }
        // R12M：端口留空视为默认 1080（主窗口设备代理卡不再预填端口）。
        guard item.portText.isEmpty || item.requestedPort != nil else { return "端口须为 1 至 65535 的整数" }
        let port = item.requestedPort ?? 1080
        for other in items where other !== item && other.busy {
            if other.requestedPort == port {
                return "端口 \(port) 已由 \(other.displayName) 使用"
            }
            if item.mode == .cloudflare, other.mode == .cloudflare,
               let device = item.deviceID, device == other.deviceID {
                return "此设备已在 \(other.displayName) 上连接或运行"
            }
        }
        if item.mode == .cloudflare && item.deviceID == nil {
            return item.keyHex.isEmpty ? "请输入该 NPC 的设备密钥" : "设备密钥须为 64 位十六进制字符"
        }
        return nil
    }

    func start(_ item: ProxyController) {
        let port = item.requestedPort ?? (item.portText.isEmpty ? 1080 : nil)
        guard !item.busy, problem(for: item) == nil, let port else { return }
        item.start(port: port)
    }

    func stopAll() {
        for item in items { item.stop() }
    }

    func close() {
        stopAll()
        for item in items {
            item.keyHex = ""
            item.username = ""
            item.password = ""
        }
    }
}
