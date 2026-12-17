批次 R05 / report
状态 DONE
改动 npc/report/main.go、npc/report/main_test.go
结果 从协调者捕获树恢复并保留 R02 收口修复（单独 -h/-help/--help 帮助写 stderr 退出 0、strings.Cut 只切一次、嵌套参数用例），在此之上新增 --local-sample：前台固定 4 条、每秒一条首条立即、进程内随机生成一次 ID 贯穿四行、写失败立即停、结束退出不联网不持久化，原离线行为不变
测试 GOCACHE="$PWD/build/pi/report/cache" GOPROXY=off go test -count=1 ./npc/report，通过 14、失败 0（收口 10 项 + 注入时钟/sleep 新测试 4 项），另做真实 3 秒冒烟
边界 真实秒级节奏仅冒烟一次；并发调用与 Windows/Linux 未覆盖
阻塞 无
日志 build/pi/report/test-r05.log
