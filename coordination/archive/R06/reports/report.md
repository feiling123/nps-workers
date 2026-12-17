批次 R06 / report
状态 DONE
改动 仅新增 scripts/test-local-sample.py
结果 标准库脚本验证 --local-sample 单次前台运行：恰好 4 行 JSON、四行共用同一 32 位小写十六进制 ID、平台架构与真实主机一致、reported_ms 递增且自然退出 0，混用 -id/重复/带值/多余参数时非零退出且 stdout 无输出，每次调用 30 秒超时防挂起
测试 python3 -B scripts/test-local-sample.py build/pi/report/report-cli（build/pi/report 下自建二进制），通过 1、失败 0；两项负向假工具自检均正确报错拒绝
边界 挂起超时路径未实测（需等待 30 秒）；Windows/Linux 真机未验证
阻塞 无
日志 build/pi/report/test-r06.log
