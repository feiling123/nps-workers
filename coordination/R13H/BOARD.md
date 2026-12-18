# R13H 断线提示与日志脱敏
仅做诊断。连接、认证规则、退出状态与时机保持原样。禁止实现重连、守护、持久化或更改转发行为。只用 read/edit/write，禁止命令、联网、Git、配置、build/、任何真实凭证。各自只改指定文件，交接写 coordination/R13H/reports/角色名.md，简述验证范围，由协调者测试。
协调者处理 client.go、ws.go、relaydemo/main.go 和新增错误/日志描述。包 relay 将提供导出错误 ErrVersion、ErrDenied（由 worker 负责定义）、ErrIdle（协调者定义）、*CloseError{Code uint16}，空帧 Code=0 表示未提供。CloseError 兼容 errors.Is(err,ErrOffline)；握手阶段保留 ErrHandshake。显示仅白名单文案与数字码，不输出远端自由文本。EOF 原因未知，不断言重部署。
