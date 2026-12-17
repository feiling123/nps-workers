批次 R11 / worker
状态 DONE
改动 新增 cloud/relay/frames.mjs（relay-v1 编解码）、cloud/relay/room.mjs（RelayRoom DO：双端 WS、按 streamID 建流双向转发、HMAC-SHA256 挑战应答仅存指纹哈希、OPEN/CLOSE/RESET/ACK/心跳、5 秒心跳与 15 秒无活动整房拆除）、cloud/relay/index.mjs（按 device_id 路由至 DO）、cloud/relay/relay.test.mjs
结果 Miniflare（取自 cloud/deploy/node_modules，v5 workers/manifest 形态）本地合同测试全绿：握手拒绝错钥与未注册、200KiB 四帧分片重组与双向数据、重复 OPEN/未知流/断流 RESET、一端离开全流 RESET 并关房、心跳保活与空闲 4000 拆除、编解码非法帧拒绝
测试 node --test cloud/relay/relay.test.mjs，通过 6，失败 0（复跑稳定）；node --check 四文件通过
边界 未覆盖真实 WSS/TLS、D1 持久注册表、多设备并发与吞吐、npc/mac 真实客户端（M4/M5）；v5 alarm 经 state.storage.setAlarm
阻塞 无
日志 build/pi/worker/relay-test-r11.log
