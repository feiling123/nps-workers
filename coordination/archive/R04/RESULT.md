# R04 本地验收通过

原始交接见 [mac](reports/mac.md)、[worker](reports/worker.md)、[report](reports/report.md)。在 macOS arm64 运行 `GOPROXY=off make local-acceptance`，退出码 0。日志为 build/pi/R04/acceptance.log。

- make verify 和单份报告联调通过。重建 30 组合成数据，Swift 181 项检查、正常对照及 7 个反例、输入生成器 8 项回归全部通过。
- 临时 D1 审计空结果正确。写入 52 条合成事件，协调者打乱时间分组以识别错误排序。逐行核验最新 50 条、同刻次序、公开字段与外层结构。
- 实际 AppKit 应用读入两个文件，区分 1 毫秒差异、保留第一份、清空显示。未人工操作文件选择器，未验证真实注册、在线或云端。
