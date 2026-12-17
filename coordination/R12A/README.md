# 协调者验收

1. 逐一确认三个 Pi 的实际反馈、改动范围与测试边界，修复问题后重新验证。
2. 运行 `GOPROXY=off make local-acceptance`。在同一目录串行执行，需本机回环端口、AppKit 与 OpenSSL。
3. 单独复测同机监测用 `GOPROXY=off make presence-check`。验证两个前台进程经双向 TLS、临时 D1 和本地 Worker 传给 AppKit，停止一端后等 15 秒验证另一端继续上报，检查失效清单与移除行为。
4. 测试使用临时数据。不得把两个进程记录成两台真实设备，也不得把本地结果记录成云端验收。
