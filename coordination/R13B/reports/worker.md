批次 R13B / worker
状态 DONE
改动 新增 cloud/relay/multi-proxy-check.mjs
结果 本地三台驱动：临时 Miniflare（随机 ADMIN_KEY、RELAY_PATH=/tunnel）建档 A/B/C，各配独立回环后端（ping→A/B/C 换行、可多次、保持连接）与独立 build/proxy-npc，就绪后拉起 build/multi-proxy-tests（唯一参数端口，stdin 一行三密钥 JSON+换行 EOF，--example-ports 透传为第二参数），按行读 stdout，遇独立 REVOKE_B 行删 B 确认 204，并断言 Swift 退出 0、曾撤销、A/C 侧 npc 仍在线而 B npc 以 0 退出
测试 未执行（需协调者先编译 build/proxy-npc 与 build/multi-proxy-tests，再运行 node cloud/relay/multi-proxy-check.mjs）
边界 未固定 1080–1082 端口（Swift 自选）；Swift 内部代理行为与真实多客户端未覆盖；密钥仅经 stdin/进程参数传递，回显做了遮蔽
阻塞 无
日志 无
