# R03 本地批量联调通过

[mac](reports/mac.md)、[worker](reports/worker.md)、[report](reports/report.md) 均交接。首轮有两个测试进程共用 build 文件，在停止其他写入后由协调者重新串行执行 make local-batch，最终结果见 build/pi/R03/local.log。

- 用同一台 Mac 的离线程序生成 30 个不同虚构 ID。测试程序向临时 D1 写入 30 组前后快照，查询仍经只读接口。重复和过时写入未覆盖新版。停用一条后其余 29 条保持可查。
- 协调者补上反向比较、输入异常处理。Swift 合计 181 项通过。正常对照通过，7 种损坏数据均以非零状态拒绝。
- 只验证本地数据一致性，不计作实机在线、容量、实时同步或云端验收。
