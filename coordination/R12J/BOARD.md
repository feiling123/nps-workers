# R12J · 代理体验四项：免密启动、端口重启修复、可选认证、请求日志

上轮 [R12I](../R12I/RESULT.md) 收口后所有者实测反馈：①启动代理不应再次输入设备密钥；②停止后同端口无法再启动（疑 LoopbackProxy.stop 未关监听 fd）；③希望支持自定义代理用户名密码；④开启后实时显示请求时间与目标 host。本批次不联网、不部署、不提交 Git、只使用合成数据。

## 契约

- **钥匙串密钥**：管理端 issue/rotate 成功即把 64hex 密钥写入本机钥匙串（键 = record_id，复用 NotesStore 的 SecItem 模式）；代理标签页选中设备自动填充（可手动覆盖）；remove 设备删除条目、rotate 替换、disconnect 保留（钥匙串与内存凭证分离，窗口关闭仍清内存，重开自动回填）。删除钥匙串条目需在文档注明风险边界（同登录会话内可被读取）。
- **端口重启修复**：stop() 显式 `Darwin.close(fd)`（幂等防双关，deinit 判断已关）；排查并切断 LoopbackProxy 持有环；回归测试：同条目 启→停→启（同端口）两轮、停止后其他条目复用该端口。
- **可选认证**：每条代理可配置用户名/密码（空 = 无鉴权，行为与现状完全一致）。SOCKS5：问候方法集 [0x00,0x02]，客户端选 0x02 时走 RFC1929 子协商（1+ulen+user+1+plen+pass，校验成功回 [0x01,0x00]，失败回 [0x01,0x01] 并断开；仅支持 0x00 时保持现状）；HTTP CONNECT：要求 Proxy-Authorization: Basic，失败回 407。凭据仅内存（随条目生命周期，窗口关闭清空）。
- **请求日志**：内存环形缓冲（最近 200 条）：连接时间（HH:mm:ss）、目标 host:port、结果（建立/拒绝/认证失败）；在 ProxySession 解析出 CONNECT 目标处经回调上报；UI 于代理详情下方实时列表展示；停止清空；不落盘、不含请求载荷与凭据。
- 冒烟与既有 window-test/proxy-check/multi-proxy-check 回归全过；受影响断言（如关闭清空 keyHex）按新语义更新。

## 分工

- [nps-mac](mac.md) 四项实现 + 回归
- [nps-worker](worker.md) multi-proxy-check 重启场景
- [nps-report](report.md) 文档同步

协调者负责集成、local-acceptance、提交。本机资料功能的去留为独立决策，不在本批（见对话说明）。
