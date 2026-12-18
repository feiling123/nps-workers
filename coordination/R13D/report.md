只修改 npc/relay/handshake.go、handshake_test.go、client_test.go。落实 BOARD 的 Go 版本条件，不接受缺版本或版本错误的 challenge / welcome，返回明确不兼容错误，response 标出 protocol，更新相关已有测试桩，加入版本失败测试。不要改握手 HMAC 逻辑和其他客户端代码。
