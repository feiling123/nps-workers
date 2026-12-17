批次 R12D / report
状态 DONE
改动 新增 docs/npc-build.md（Pi 交付，表格待填）；协调者回填六平台大小与 SHA-256，并修复 scripts/build-npc.sh 两处缺陷
结果 源码核实发现真实 bug：npc 无 -wss 标志（仅 -ws，接受 wss://host）、-target 必填无默认值——README 与 cloud-e2e.sh 的 -wss 已由协调者改正，build-npc.sh 注释与全角括号变量名 bug（$EXT（ 被解析为未定义变量）一并修复
测试 协调者代跑：六平台 build-npc.sh 全部退出码 0（CGO_ENABLED=0 纯静态，5.1–5.8MB）；产物 shasum 见 build/pi/report/npc-shasum.txt
边界 未在真实 Windows/Linux 设备运行产物；开机自启仅文档建议
阻塞 无（发现的问题已由协调者全部修复）
日志 build/pi/report/build-*.log、npc-shasum.txt
