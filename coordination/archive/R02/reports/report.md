批次 R02 / report
状态 DONE
改动 npc/report/main.go、npc/report/main_test.go、npc/README.md
结果 抽出可测 run 函数与手写参数解析，-id 缺值/空值/重复/非法、未知参数、位置参数均以退出码 1 正常退出，stdout 为空且错误不回显输入值，无参数仍随机生成，导出格式未变
测试 GOCACHE="$PWD/build/pi/report/cache" GOPROXY=off go test -count=1 ./npc/report，通过 9、失败 0（含原 6 项）
边界 未在 Windows/Linux 真机验证；main 的 os.Exit 进程级退出码由本机二进制冒烟手测覆盖未入 go test
阻塞 无
日志 build/pi/report/test.log
