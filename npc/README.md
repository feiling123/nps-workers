# 设备资料报告

[report](report/main.go) 是手动运行一次的本机资料导出工具。它只输出随机记录 ID、运行系统、处理器架构和 UTC 毫秒时间。默认每次新建随机 ID，可显式指定已有记录标识。该标识不是凭证，不能证明设备身份。程序不会联网、常驻或建立会话。

目前只有 macOS arm64 本机记录经过本地联调。Windows x64、Linux x64 尚未验证。完整 NPC 注册与在线同步未交付。详见[联调记录](../docs/verification-05.md)。

## 本机前台采集模式

单独传入 `--local-sample`，进程会生成一次临时 ID，立即输出一行，随后每秒一行，共四行。各行沿用原四字段 JSON。此模式不可和 `-id` 混用，不接受命令输入，写入失败立即停止。可以从仓库根目录运行 `go run ./npc/report --local-sample` 单独观察，或用 `make local-capture` 与本地临时数据库和 macOS 窗口一起验证。下文的单行输出约定适用于默认模式。

## 使用示例

在仓库根目录手动运行：

```sh
# 无参数：每次随机生成新的 32 位小写十六进制记录 ID
go run ./npc/report

# 显式指定已有本地记录 ID，空格或 = 赋值均可
go run ./npc/report -id 0123456789abcdef0123456789abcdef
go run ./npc/report -id=0123456789abcdef0123456789abcdef
```

单独使用 `-h`、`-help` 或 `--help` 时，帮助写入 stderr，stdout 为空，退出码为 0。

导出成功时退出码为 0，仅向 stdout 输出一行四字段 JSON，stderr 为空。以下情况一律失败，退出码为 1，stdout 不输出任何内容，错误信息写入 stderr 且不回显输入值：`-id` 缺少取值、取值为空（省略该参数才会随机生成）、重复指定、非 32 位小写十六进制、未知参数、多余位置参数。失败均为受控报错后正常退出，不会崩溃或挂起。命令行行为由 [report/main_test.go](report/main_test.go) 的 run 层测试覆盖。

输出合同：单次运行输出一行 JSON，字段固定为 device_id、platform、architecture、reported_ms。device_id 为 32 位小写十六进制，缺省时每次随机生成，显式指定时不接受其他格式；platform 取 darwin/linux/windows，architecture 取 arm64/amd64；reported_ms 为 UTC 毫秒，亚毫秒截断。参数错误与输出写入失败均报错并以非零状态退出。该合同由 [report/main_test.go](report/main_test.go) 覆盖，可运行 `GOCACHE="$PWD/build/pi/report/cache" GOPROXY=off go test -count=1 ./npc/report` 复核。
