批次 R12K / worker
状态 DONE
改动 Makefile（重写）、scripts/ 8 个、cloud/local/ 6 个（单行墓碑，待协调者 git rm）
结果 删除清单：scripts/{test-store.sh, release-inventory.py, batch-input.py, check-batch-errors.py, check-capture-ui.py, test-local-sample.py, test-batch-input.py, test-inventory.sh}、cloud/local/{check.mjs, presence-demo.mjs, presence-worker.mjs(+.test), monitor-server.mjs(+.test)}；Makefile 删除 snapshot-check/local-inventory/local-batch/capture-*/presence-*/inventory-* 目标与 .PHONY、verify 去除 snapshot-check 依赖及 test-store.sh 与 test-macos-config.py 行（两行断言 grep '云端中继尚未验收' 原样保留）、local-acceptance 新链＝verify+admin-check+proxy-check+admin-client-check --window-test+新增 cloud-e2e-build（镜像 scripts/cloud-e2e.sh 构建段）；按 grep 规则保留 inventory-build.py（macos/build.sh 仍调用其打包，待 R12K-mac 删段后方可删）、capacity_report.py（仅文档链，归 report 卡）、test-macos-config.py 文件本体（任务 2 未列，RelayConfig 为保留特性）、cloud/local/package.json；cloud/tests 探查无 presence/capture/batch 用例（只读 Worker 域）未改动
测试 未执行（协调者实跑 make check、make verify、make local-acceptance 并对墓碑文件 git rm）
边界 macos/ 零触碰（R12J-mac 并行）；check/preview/worker-check/macos-preview/admin-check/proxy-check/deploy-* 本地检查原样保留；墓碑文件语法合法（纯注释）
阻塞 无
日志 无
