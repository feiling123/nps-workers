批次 R01 / report
状态 DONE
改动 npc/report/main_test.go、npc/README.md
结果 为离线单次报告补 5 项合同测试（字段白名单、缺省随机标识、指定标识格式与拒写、UTC 毫秒精度与时区无关、输出失败传播），未发现实现问题，未改 main.go
测试 GOCACHE="$PWD/build/pi/report/cache" GOPROXY=off go test -count=1 ./npc/report，通过 6、失败 0
边界 未直接测试 main 的命令行参数解析与退出码；非 darwin/arm64 平台、上报不晚于接收的核对属 worker 侧
阻塞 无
日志 build/pi/report/test.log
