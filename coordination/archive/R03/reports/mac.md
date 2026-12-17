批次 R03 / mac
状态 DONE
改动 新增 macos/tests/BatchTests.swift（未改任何产品代码）
结果 独立 @main 核验器：严格校验输入 30 份四字段契约（ID 为 1…30 递增 32 位小写十六进制）与输出 before/after 五字段快照，跨文件一致（同 ID、平台架构不变、before=原始-1、after=原始、observed 同一参考时间），用现有 parse 与 R02 比较逻辑判 30 对顺序，不同 ID 不可比较；坏输入非零退出给简短错误不崩溃
测试 swiftc 仅编译 BatchTests.swift+StatusSnapshot.swift 通过；自造正例 151 项通过 0 失败；19 个反例（数量/字段/ID/顺序/毫秒/observed/时序/大小写/坏 JSON/缺文件/缺参数）全部拒绝且无崩溃；make snapshot-check 46 项通过 0 失败
边界 真实 build/batch-input.json 与 batch-output.json 联跑未执行（本轮尚未生成，输出文件暂为占位）；reported_ms 的离线命令出处无法从文件核验；留协调者收口用 build/pi/mac/batch-tests 复跑
阻塞 无
日志 build/pi/mac/R03-batch-tests.log、build/pi/mac/R03-snapshot-check.log
