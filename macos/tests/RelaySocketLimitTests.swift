import Foundation

/// R13D（BUG-06）离线测试：RelayReceiveBuffer 的容量判定、拒绝与清空。
/// 纯值类型断言，无网络；与 macos/RelaySocket.swift 一起编译运行。
@main
struct RelaySocketLimitTests {
    static func main() {
        var passed = 0
        var failed = 0
        func check(_ label: String, _ condition: @autoclosure () -> Bool) {
            if condition() { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
        }

        let limit = RelayReceiveBuffer.limit
        check("上限为 2 MiB", limit == 2 * 1024 * 1024)

        // 边界：恰好等于上限时接受。
        var exact = RelayReceiveBuffer()
        check("整段恰好上限可接受", exact.append(Data(count: limit)))
        check("恰满时未溢出未关闭", exact.data.count == limit && !exact.overflowed && !exact.closed)
        check("恰满时可读出全部", exact.read(max: limit * 2)?.count == limit)
        check("读空后再读为 nil", exact.read(max: 1024) == nil)

        // 边界：分片累积至恰好上限仍接受。
        var partial = RelayReceiveBuffer()
        for _ in 0..<4 { check("分片接受", partial.append(Data(count: 512 * 1024))) }
        check("累计恰为上限", partial.data.count == limit && !partial.overflowed)

        // 拒绝：超限一个字节即溢出并清空。
        var over = RelayReceiveBuffer()
        _ = over.append(Data(count: limit))
        check("超限一字节被拒绝", !over.append(Data([0x00])))
        check("溢出置标记并关闭", over.overflowed && over.closed)
        check("溢出清空积压", over.data.isEmpty)
        check("溢出后读取返回 nil", over.read(max: 1024) == nil)
        check("溢出后继续拒收", !over.append(Data([0x01])))

        // 分片累计超限：此前已接受的数据一并清空。
        var grown = RelayReceiveBuffer()
        _ = grown.append(Data(count: limit - 1))
        check("累计超限被拒绝", !grown.append(Data(count: 2)))
        check("累计超限清空", grown.data.isEmpty && grown.overflowed && grown.closed)

        // 已关闭后拒收（常规关闭保留未读积压供排空，沿用原语义）。
        var sealed = RelayReceiveBuffer()
        _ = sealed.append(Data([0x01, 0x02]))
        sealed.close()
        sealed.close()
        check("关闭幂等标记", sealed.closed)
        check("常规关闭保留未读积压", sealed.data.count == 2)
        check("关闭后拒收", !sealed.append(Data([0x03])))
        check("关闭后积压不变", sealed.data.count == 2)
        check("常规关闭后仍可排空", sealed.read(max: 8) == Data([0x01, 0x02]))
        check("排空后读取为 nil", sealed.read(max: 8) == nil)

        // 空片段为无操作，不触发上限。
        var empty = RelayReceiveBuffer()
        check("空片段接受", empty.append(Data()))
        check("空片段不积压", empty.data.isEmpty && !empty.closed && !empty.overflowed)

        // 读取按 max 截取并前移。
        var reader = RelayReceiveBuffer()
        _ = reader.append(Data((0..<10).map { UInt8($0) }))
        check("按 max 截取", reader.read(max: 4) == Data([0, 1, 2, 3]))
        check("剩余可续读", reader.read(max: 100) == Data((4..<10).map { UInt8($0) }))

        if failed > 0 { exit(1) }
        print("PASS: relay socket receive buffer limit (\(passed) checks)")
    }
}
