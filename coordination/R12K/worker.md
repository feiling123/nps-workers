只修改 Makefile、scripts/ 下测试脚本、cloud/local/ 下本地检查脚本。**不得触碰 macos/ 任何文件**（R12J-mac 正在写）。任务：

1. Makefile：删除依赖被移除功能的专属目标与引用：local-batch、capture-*（capture-build/local-capture/capture-check/capture-tests）、presence-*（presence-build/presence-tests/presence-check/local-presence）、inventory-check/inventory-tests、snapshot-check、local-inventory；local-acceptance 链缩为 verify + admin-check + window/proxy 检查 + cloud-e2e 构建段；verify 链里的 sh macos/test-store.sh、scripts/test-macos-config.py 等被移除项同步删除（保留 release-check、account-test、filter-test 等 App 无关项）。注意 grep '云端中继尚未验收' 等既有断言链不得断裂（保留的行不变）。
2. scripts/：删除 test-store.sh、inventory-build.py、release-inventory.py、batch-input.py、check-batch-errors.py、check-capture-ui.py、test-local-sample.py、test-batch-input.py、test-inventory.sh、capacity_report.py？——先 grep 引用再删：仅删除引用链完全随目标移除的脚本；仍被保留目标引用的留下。删除前列出清单到报告。
3. cloud/local/：删除 presence-*、capture*、monitor-server、batch 相关 .mjs 与其 .test.mjs（保留 admin/client 相关与 check.mjs 若仍被保留目标引用）。cloud/tests/ Python 单测中对应用例一并清理（make check 的 unittest discover 不得失败）。
4. 交付物：`make check`、`make verify`（不含已删目标）、`make local-acceptance`（新链）在干净状态可跑通——由协调者实跑，你只保证语法与引用一致（node --check / python -m py_compile）。

测试日志放 build/pi/worker。
