只修改 macos/ 下文件。契约见 [BOARD.md](BOARD.md)。任务按优先级：

1. **端口重启修复**（先修 bug）：LoopbackProxy.stop() 在 listener.cancel() 后显式 `Darwin.close(fd)`（用原子/锁保护的 closed 标志防 deinit 双关，deinit 仅在未关时关）；排查引用环（clients 闭包、cancel handler）。回归：ProxyLoopbackTests 增加同端口 启→停→再启 两轮收发用例；ProxyWindow.checkUI 或新增用例覆盖条目级启停重启。
2. **钥匙串密钥**：AdminWindow.issue/rotate 的 Issued 返回值落 Keychain（服务名如 "nps-workers.device-key"，账户 = record_id；复用 NotesStore.swift 的 SecItem 封装模式，可抽公共 helper）；remove 设备时 SecItemDelete；代理标签页选中设备后 keyHex 默认从钥匙串读取（读取失败回退手填，UI 提示来源「钥匙串/手动」）；rotate 覆盖旧条目。窗口关闭清内存语义不变（重开自动回填）。相关测试用临时钥匙串或注入式 stub 避免污染真实钥匙串（参考 test-store.sh 的隔离思路）。
3. **可选认证**：ProxyController 增加 username/password（@Published，内存）；canStart 不受影响；LoopbackProxy 握手路径：SOCKS5 方法集 [0x00,0x02]（配置了凭据时）或 [0x00]（未配置）；RFC1929 子协商校验；HTTP CONNECT 校验 Proxy-Authorization Basic（常时比较）；拒绝回 [0x01,0x01] 断开 / 407。ProxyHandshake/ProxySession 测试补：无凭据现状回归、正确凭据通过、错误凭据拒绝、SOCKS5 选 0x00 被拒（配置了凭据时）。
4. **请求日志**：ProxyController 增 `entries: [RequestEntry]`（@Published，环形 200）；LoopbackProxy backend 回调携带 (target, result)（在 ProxySession 解析出 CONNECT 目标与握手完成/失败处上报）；UI：代理详情下方 List 实时显示（时间、目标、结果三列，等宽字体）；stop()/窗口关闭清空。不落盘。
5. 冒烟/checkUI 按新语义更新；`$VAR` 后全角标点用 `${VAR}`；禁止 @State 宏（CLT 无插件，用 @Published）。

测试日志放 build/pi/mac。
