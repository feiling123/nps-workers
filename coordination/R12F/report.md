只修改 npc/relay/（URL 解析与路径拼接）、npc/relaydemo/（参数透传核对）、scripts/cloud-e2e.sh、macos/tests/RelayEndToEndTests.swift（仅参数扩展）、docs/npc-build.md、README.md、docs/github-push-checklist.md。契约见 [BOARD.md](BOARD.md)。任务：

1. npc/relay：URL 形态扩展按契约（wss/https/ws/http/裸 host:port，可选 path，尾斜杠归一）。定位现有 host 解析（ws.go 的 URL 处理）与 Dial/Handshake 的路径拼接（现为固定 `/relay/<id>/<side>`），改为 base path + `/<device_id>/<side>`。裸 host:port 行为完全不变（默认 /relay）。HTTPS 形态 ≡ wss、HTTP ≡ ws。
2. npc/relaydemo：`-ws` 参数与 injectedURL 均接受新形态（透传给 relay.Dial，核对无需改动逻辑）。device-selfcheck.sh 无需改（URL 直传）。
3. 测试：ws_test/handshake_test/client_test 增加用例——带路径解析（`wss://h/api/`→host=h path=/api）、https 等价 wss、尾斜杠归一、裸 host 默认路径、路径拼接 `/<id>/npc` 断言。`go test -race ./npc/...` 全绿。
4. scripts/cloud-e2e.sh：新增可选第二参数 `<中继路径前缀>`（默认空 → /relay）。注册仍固定 /register。npc 参数与 RelayEndToEndTests 传入该前缀；打印值便于核对。macos/tests/RelayEndToEndTests.swift：参数表末尾增加 relayPath（第七参，缺省按 /relay，兼容旧六参调用）。
5. 文档：docs/npc-build.md 的构建命令示例改用完整 URL 形态（如 `https://www.test.com/api/`）并说明等价关系；README 旧版演示流程 npc 行补一句支持完整 URL；github-push-checklist.md 增加 ADMIN_PATH/RELAY_PATH 决策项（生成、注入、两前缀保存）。

纪律：`$VAR` 后跟全角标点必须 `${VAR}`。不改 cloud/、macos/（除 RelayEndToEndTests.swift 参数）。测试日志放 build/pi/report。
