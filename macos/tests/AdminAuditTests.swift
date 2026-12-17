import Foundation

/// R12C：AdminAudit 管理操作审计解析测试。独立命令行程序，编译仅需要
/// 本文件与 macos/AdminAudit.swift。样本全部自造，不含设备名与密钥。
@main
struct AdminAuditTests {
    static func main() {
        var passed = 0
        var failed = 0
        let now: Int64 = 2_592_000_000_000
        let window: Int64 = 2_592_000_000  // 30 天（毫秒），边界计入窗口。

        func event(at: Int64 = now - 1_000, actor: String = "owner", action: String = "rename",
                   record: String = "11111111111111111111111111111111",
                   result: String = "success") -> [String: Any] {
            ["at_ms": at, "actor": actor, "action": action, "record_id": record, "result": result]
        }
        func audit(_ events: [[String: Any]], now: Int64 = now) -> Data {
            try! JSONSerialization.data(withJSONObject: ["now_ms": now, "events": events])
        }
        func accept(_ label: String, _ data: Data, _ verify: (AdminAudit) -> Bool) {
            do {
                if verify(try AdminAudit.parse(data)) { passed += 1 }
                else { failed += 1; print("FAIL: \(label)") }
            } catch {
                failed += 1
                print("FAIL: \(label)（应被接受）：\(error)")
            }
        }
        func reject(_ label: String, _ data: Data) {
            do {
                _ = try AdminAudit.parse(data)
                failed += 1
                print("FAIL: \(label)（应被拒绝）")
            } catch { passed += 1 }
        }

        // 空列表与看板样例。
        accept("空列表接受", audit([])) { $0.events.isEmpty }
        let board = Data(#"{"now_ms":19000,"events":[{"at_ms":18000,"actor":"owner","action":"rename","record_id":"11111111111111111111111111111111","result":"success"}]}"#.utf8)
        accept("看板样例解析", board) {
            $0.events.count == 1 && $0.events[0].at_ms == 18_000 && $0.events[0].actor == "owner"
                && $0.events[0].action == "rename"
                && $0.events[0].actionTitle == "改名"
                && $0.events[0].resultTitle == "成功"
                && $0.events[0].utcTime == "1970-01-01T00:00:18.000Z"
                && $0.events[0].record_id == "11111111111111111111111111111111"
                && $0.events[0].result == "success"
        }

        // 合法历史：时间非递增，四种 action 与三种 result 均出现。
        accept("合法多事件历史", audit([
            event(at: now, action: "rotate", result: "stale"),
            event(at: now - 1_000, action: "create"),
            event(at: now - 2_000, action: "delete", result: "disabled"),
        ])) { $0.events.count == 3 && $0.events[0].action == "rotate" }

        // 数量上限。
        let fifty = (0..<50).map { event(at: now - Int64($0)) }
        accept("恰好 50 项接受", audit(fifty)) { $0.events.count == 50 }
        reject("51 项拒绝", audit(fifty + [event(at: now - 50)]))

        // 时间范围：最近 30 天（含边界）且不晚于 now。
        accept("边界 30 天整接受", audit([event(at: now - window)])) { $0.events.count == 1 }
        reject("超过 30 天拒绝", audit([event(at: now - window - 1)]))
        accept("at 等于 now 接受", audit([event(at: now)])) { $0.events.count == 1 }
        reject("at 晚于 now 拒绝", audit([event(at: now + 1)]))

        // 排序：at_ms 必须非递增。
        reject("时间递增拒绝", audit([event(at: now - 1_000), event(at: now)]))
        accept("时间相等接受", audit([event(at: now - 1_000, action: "rotate"),
                                      event(at: now - 1_000, action: "delete")])) { $0.events.count == 2 }

        // 枚举与 actor。
        reject("action 非法拒绝", audit([event(action: "login")]))
        reject("result 非法拒绝", audit([event(result: "failed")]))
        reject("actor 非 owner 拒绝", audit([event(actor: "admin")]))

        // 坏 ID。
        reject("record_id 31 位拒绝", audit([event(record: "0123456789abcdef0123456789abcde")]))
        reject("record_id 大写拒绝", audit([event(record: "0123456789ABCDEF0123456789ABCDEF")]))

        // 泄露额外字段：任何一项多余字段都使整批拒绝。
        var leak = event(at: now - 2_000)
        leak["name"] = "Mac"
        reject("设备名额外字段整批拒绝", audit([event(), leak]))
        var secret = event(at: now - 3_000)
        secret["request_body"] = "x"
        reject("请求正文额外字段整批拒绝", audit([secret, event(at: now - 4_000)]))

        // 顶层与数值契约。
        reject("now_ms 为 0 拒绝", audit([], now: 0))
        reject("now_ms 超 JS 安全整数拒绝", audit([], now: 9_007_199_254_740_992))
        reject("顶层额外字段拒绝",
               try! JSONSerialization.data(withJSONObject: ["now_ms": now, "events": [], "extra": 1]))
        var key = event(at: now - 5_000)
        key["key"] = "synthetic"
        reject("事件含 key 字段拒绝", audit([key]))

        if failed > 0 { exit(1) }
        print("PASS: AdminAudit parse (\(passed) checks)")
    }
}
