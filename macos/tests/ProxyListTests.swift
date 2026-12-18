import Foundation
import Darwin

/// R13B：ProxyList 多 NPC 独立本机端口模型测试（ProxyList/ProxyController
/// 模型由 Codex 实现，本文件只按契约调用）。编译需要本文件、
/// macos/ProxyList.swift、macos/ProxyLoopback.swift 及模型其余依赖
///（AppSettings 由 ProxyTestConfig.swift 提供，此处不重复声明）。密钥全部为合成值，
/// 实际启动仅在 .demo 模式、仅本机回环；不联网、不落盘。
@main
@MainActor
struct ProxyListTests {
    static func main() {
        var passed = 0
        var failed = 0

        func check(_ label: String, _ condition: @autoclosure () -> Bool) {
            if condition() { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
        }

        /// 主运行循环空转让异步状态落地（无 AppKit 环境）。
        func spin(until condition: @autoclosure () -> Bool, timeout: TimeInterval) -> Bool {
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                if condition() { return true }
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
            return condition()
        }

        /// 短暂监听取一个空闲回环端口后立即释放。
        func grabPort() -> UInt16? {
            guard let proxy = try? LoopbackProxy(backend: { _ in nil }) else { return nil }
            let port = proxy.port
            proxy.stop()
            return port
        }

        /// 以纯 POSIX connect 验证本机端口是否有监听者。
        func canConnect<P: BinaryInteger>(port: P) -> Bool {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return false }
            defer { Darwin.close(fd) }
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = in_port_t(clamping: port).bigEndian
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            return withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                }
            }
        }

        let keyA = String(repeating: "a1", count: 32)
        let keyB = String(repeating: "b2", count: 32)

        // R12I：默认空列表，自行添加三台。
        let list = ProxyList()
        check("默认空列表", list.items.isEmpty && list.selectedID == nil)
        for _ in 0..<3 { list.add() }
        check("添加三条", list.items.count == 3)
        check("默认名称", list.items.map(\.name) == ["代理 1", "代理 2", "代理 3"])
        check("默认端口", list.items.map(\.portText) == ["1080", "1081", "1082"])
        check("默认模式", list.items.allSatisfy { $0.mode == .cloudflare })
        check("默认未运行", list.items.allSatisfy { !$0.running && !$0.busy })
        check("默认密钥为空且校验不通过", list.items.allSatisfy { $0.keyHex.isEmpty && list.problem(for: $0) != nil })

        // 校验：非法端口与非法密钥。
        let a = list.items[0]
        let b = list.items[1]
        let c = list.items[2]
        a.keyHex = keyA
        check("合法端口与密钥通过", list.problem(for: a) == nil)
        // R12M：空端口视为默认 1080（合法）；其余非法值仍拒绝。
        a.portText = ""
        check("空端口默认 1080", list.problem(for: a) == nil)
        for bad in ["0", "65536", "abc", " 1080", "1080x", "１０８０"] {
            a.portText = bad
            check("非法端口拒绝 \(bad)", list.problem(for: a) != nil)
        }
        a.portText = "1080"
        for bad in [String(repeating: "a1", count: 31) + "a",
                    "zz" + String(repeating: "a1", count: 31),
                    keyA + "0"] {
            a.keyHex = bad
            check("非法密钥拒绝", list.problem(for: a) != nil)
        }
        a.keyHex = keyA
        check("恢复合法后通过", list.problem(for: a) == nil)

        // 实际启动（.demo 模式 + 随机回环端口）与冲突拒绝。
        var ports: [UInt16] = []
        for _ in 0..<64 where ports.count < 3 {
            if let port = grabPort(), !ports.contains(port) { ports.append(port) }
        }
        guard ports.count == 3 else { print("FAIL: 无法获取空闲回环端口"); exit(1) }

        a.mode = .demo
        a.portText = String(ports[0])
        b.mode = .demo
        b.keyHex = keyB
        b.portText = String(ports[1])
        c.mode = .demo
        c.keyHex = keyA   // 与 a 同设备
        c.portText = String(ports[2])

        list.start(a)
        check("demo 模式启动成功", spin(until: a.running, timeout: 5))
        check("demo 模式实际监听", a.running && canConnect(port: ports[0]))

        b.portText = String(ports[0])
        check("端口冲突校验拒绝", list.problem(for: b) != nil)
        list.start(b)
        check("端口冲突不启动", !spin(until: b.running, timeout: 1))
        b.portText = String(ports[1])
        check("恢复独立端口通过", list.problem(for: b) == nil)

        check("本机演示不占用设备身份", list.problem(for: c) == nil)
        list.start(c)
        check("本机演示可同时启动", c.running)

        // 增删。
        let countBefore = list.items.count
        list.add()
        check("add 新增一条", list.items.count == countBefore + 1)
        let added = list.items.last!
        check("add 端口为未占用的合法端口",
              added.portText.allSatisfy { $0.isASCII && $0.isNumber }
                  && (1...65535).contains(Int(added.portText) ?? 0)
                  && !list.items.dropLast().contains { $0.portText == added.portText })
        check("add 默认未运行", !added.running && !added.busy)
        added.keyHex = keyB

        list.start(b)
        check("第二条启动成功", spin(until: b.running, timeout: 5))
        list.remove(b)
        check("remove 移除条目", !list.items.contains { $0 === b } && list.items.count == countBefore)
        check("remove 停止并清空密钥", !b.running && b.keyHex.isEmpty)
        check("remove 释放端口", !canConnect(port: ports[1]))

        // 停止与清理。
        list.stopAll()
        check("stopAll 停止全部", list.items.allSatisfy { !$0.running })
        check("stopAll 保留密钥", list.items.allSatisfy { !$0.keyHex.isEmpty })
        check("stopAll 释放端口", !canConnect(port: ports[0]))
        for item in list.items { item.username = "u"; item.password = "p" }
        list.close()
        check("close 停止并清空全部密钥", list.items.allSatisfy { !$0.running && $0.keyHex.isEmpty })
        check("close 清空认证凭据", list.items.allSatisfy { $0.username.isEmpty && $0.password.isEmpty })
        check("close 保留条目", list.items.count == countBefore)

        if failed > 0 { exit(1) }
        print("PASS: ProxyList defaults, validation, conflicts, add/remove, stop and cleanup (\(passed) checks)")
    }
}
