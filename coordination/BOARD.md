# R12C · 并发与审计
上轮 [R12B](R12B/RESULT.md) 本地通过。当前 [R12C 契约](R12C/BOARD.md) 使用 Herdr nps-r02-dev，会话中的 Pi 均为 zai/glm-5.3。只使用合成数据，禁止重复派工。
- [nps-mac](R12C/mac.md) 审计解析模型
- [nps-report](R12C/report.md) Swift 边界测试
- [nps-worker](R12C/worker.md) 审计保留和字段校验
- Codex 负责服务端事务、并发冲突、界面、异常恢复和验收。
