只修改 README.md、docs/operations.md、docs/macos 相关文档（macos/README.md **可改**，但仅删段落不改代码引用行——R12J-mac 不碰此文件）。任务：

1. README.md：删除「同机设备监测」「设备状态报告导入（⌘O 段）」「独立设备离线清单」「本机前台采集」四大节及相关目录说明；「目录与进度」中 internal/inventory、npc 各离线工具、cloud/worker 等仅剩 CLI 用途的表述压缩为一句 CLI 工具说明；macos 段落同步（笔记 ⌘N 表述删除）。
2. docs/operations.md：§2 macOS 使用只剩：主窗口管理 + 本机代理 + 钥匙串 + ⌘P；§4 验证矩阵删 capture/presence/inventory/batch 相关行（保留 check/verify/admin-check/proxy-check/local-acceptance/cloud-e2e）；「本机资料」相关表述全删。
3. macos/README.md：删除设备笔记（含导出恢复）、状态报告、本机采集、监测、离线清单各节；保留主窗口/代理/管理端内容。
4. grep 全仓文档「笔记\|状态报告\|采集\|监测\|离线清单\|恢复包」核对清理（coordination/ 历史记录不改），列核对清单到报告。
5. 不改 DEVELOPMENT_PLAN.md（协调者收口时统一更新工作记录）。

测试日志放 build/pi/report。
