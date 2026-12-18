批次 R12H / worker
状态 DONE
改动 docs/admin-management.md（补「桌面主窗口即管理端（⌘D 聚焦）」一句）；Makefile 验收链核对（未改文件）
结果 grep 核对 build/dashboard.html 依赖均落在 CLI 产物（make check/filter-test）与 build/ 目录，App 包解耦后 make verify/check/macos-preview/local-acceptance 全部成立（协调者实跑 local-acceptance 61 PASS 验证）；admin-client-check.mjs 无需改动（--local-admin 入口语义保持）
测试 协调者代跑全链
边界 无
阻塞 无
日志 无
