# 本机采集与管理预览

| 批次 | 内容 | 结果 |
|---|---|---|
| R08 | 30 天恢复包、离线工具、依赖清单、应用打包 | [本地通过](archive/R08/RESULT.md) |
| R07 | 签名清单、历史、SQLite 回滚 | [本地通过](archive/R07/RESULT.md) |
| R06 | 临时 D1 并发、异常输入、状态恢复与实际窗口自检 | [通过](archive/R06/RESULT.md) |
| R05 | 本机前台采集、一次临时登记和三次刷新 | [通过](archive/R05/RESULT.md) |
| R04 | 审计结果、输入异常与毫秒显示 | [通过](archive/R04/RESULT.md) |
| R03 | 30 组合成数据与跨端对比 | [通过](archive/R03/RESULT.md) |
| R02 | 双报告对比、只读接口、离线参数 | [通过](archive/R02/RESULT.md) |

从仓库根目录执行 `GOPROXY=off make local-capture` 查看本次采集。执行 `GOPROXY=off make local-acceptance` 复测完整流程。共享产物只由协调者串行生成。当前无待派发卡片。

独立设备采用手动导入签名清单。本机采集只限一次前台运行。没有远程接入、跨机身份或持续在线判定，未修改云端。
