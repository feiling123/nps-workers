批次 R13H / worker
状态 DONE
改动 npc/relay/handshake.go、npc/relay/handshake_test.go
结果 定义哨兵 ErrVersion（“协议版本不兼容”）与 ErrDenied（“服务器拒绝连接”，供 client.go 映射），均为固定中文文案、不含远端文本；parseChallenge 与 parseVerdict 的版本不兼容改回固定包装（“挑战：%w”/“裁决：%w”，不再插入对方 protocol 字符串）；verdictMessage 增 reason 字段，denied 仅在 reason=="incompatible" 时直接返回 ErrVersion，其余 denied 保持 false,nil；成功判定、HMAC 与其它认证规则零改动；测试更新 incompatible-denied 断言并新增 TestVersionSentinels 离线用例（缺协议/旧版本命中 ErrVersion、denied 其它 reason 保持 false,nil、格式错误固定文案，均断言未信任的 UNTRUSTED-REMOTE-MARKER 文本不回显）
测试 未执行（协调者运行 go test ./npc/relay/...）
边界 仅改两份指定文件；ErrIdle/CloseError/Diagnostic 由协调者 diagnostic.go 提供，未触碰；未读 build/、配置或凭证
阻塞 无
