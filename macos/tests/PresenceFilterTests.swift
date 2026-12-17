import Foundation

/// R10：PresenceFilter 过滤与排序测试。独立命令行程序，编译需要本文件、
/// macos/PresenceFilter.swift 与 macos/Presence.swift。设备数据为自造样本。
@main
struct PresenceFilterTests {
    static func main() {
        var passed = 0
        var failed = 0

        func check(_ label: String, _ condition: @autoclosure () -> Bool) {
            if condition() { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
        }

        func device(_ id: String, platform: String, architecture: String,
                    lastSeen: Int64, samples: Int, online: Bool) -> Presence.Device {
            Presence.Device(id: id, platform: platform, architecture: architecture,
                            lastSeenMS: lastSeen, samples: samples, online: online)
        }

        func ids(_ rows: [Presence.Device]) -> [String] { rows.map(\.id) }

        // 五台设备：在线三台（b 与 c 同时刻，b 的 ID 较小；a 较早），
        // 离线两台（d 最新但离线，仍排在全部在线之后）。
        let a = device("00000000000000000000000000000001", platform: "darwin",
                       architecture: "arm64", lastSeen: 1_000, samples: 2, online: true)
        let b = device("00000000000000000000000000000002", platform: "darwin",
                       architecture: "arm64", lastSeen: 2_000, samples: 3, online: true)
        let c = device("00000000000000000000000000000003", platform: "linux",
                       architecture: "amd64", lastSeen: 2_000, samples: 5, online: true)
        let d = device("0000000000000000000000000000000f", platform: "windows",
                       architecture: "amd64", lastSeen: 9_000, samples: 8, online: false)
        let e = device("0000000000000000000000000000000e", platform: "windows",
                       architecture: "arm64", lastSeen: 8_000, samples: 1, online: false)
        let snapshot = Presence(nowMS: 1_800_000_000_000, devices: [a, b, c, d, e])

        // 排序契约：在线优先、lastSeenMS 倒序、ID 升序。
        check("空查询 mode 0 完整排序", ids(PresenceFilter.rows(snapshot, query: "", mode: 0))
              == [b.id, c.id, a.id, d.id, e.id])
        check("mode 1 仅在线", ids(PresenceFilter.rows(snapshot, query: "", mode: 1))
              == [b.id, c.id, a.id])
        check("mode 2 仅离线且按时刻倒序", ids(PresenceFilter.rows(snapshot, query: "", mode: 2))
              == [d.id, e.id])
        check("返回行保留完整字段", PresenceFilter.rows(snapshot, query: "", mode: 1).first == b)

        // 大小写不敏感搜索：ID、平台、架构。
        check("平台大写搜索", ids(PresenceFilter.rows(snapshot, query: "DARWIN", mode: 0))
              == [b.id, a.id])
        check("架构小写搜索", ids(PresenceFilter.rows(snapshot, query: "amd64", mode: 0))
              == [c.id, d.id])
        check("ID 十六进制大写搜索", ids(PresenceFilter.rows(snapshot, query: "0000000000000000000000000000000F", mode: 0))
              == [d.id])

        // 查询与 mode 组合。
        check("查询加离线模式", ids(PresenceFilter.rows(snapshot, query: "windows", mode: 2))
              == [d.id, e.id])
        check("查询加在线模式", ids(PresenceFilter.rows(snapshot, query: "windows", mode: 1)) == [])
        check("无匹配查询", PresenceFilter.rows(snapshot, query: "zzz", mode: 0).isEmpty)
        check("无效 mode 返回空", PresenceFilter.rows(snapshot, query: "", mode: 3).isEmpty
              && PresenceFilter.rows(snapshot, query: "", mode: -1).isEmpty)

        // 空快照与单台快照。
        let empty = Presence(nowMS: 1_800_000_000_000, devices: [])
        check("空快照返回空", PresenceFilter.rows(empty, query: "", mode: 0).isEmpty)
        let single = Presence(nowMS: 1_800_000_000_000, devices: [a])
        check("单台快照返回该台", ids(PresenceFilter.rows(single, query: "arm", mode: 0)) == [a.id])

        if failed > 0 { exit(1) }
        print("PASS: presence filter search, mode and ordering (\(passed) checks)")
    }
}
