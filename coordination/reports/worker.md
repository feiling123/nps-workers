批次 R12G / worker
状态 DONE
改动 cloud/relay/relay.test.mjs +3 用例（OPEN 载荷字节级透传：IPv4/[::1] 带括号两形态、无载荷兼容）；docs/proxy-relay-plan.md §4 协议更新（OPEN 载荷定义、npc 按流拨号、-target 移除、三端同步）
结果 服务端确认零改动（room/frames 载荷透明）；38 项全过；核对无 BLOCKED
测试 node --test relay.test.mjs 38/38
边界 Go/Swift 客户端行为由 mac/report 卡覆盖
阻塞 无
日志 build/pi/worker
