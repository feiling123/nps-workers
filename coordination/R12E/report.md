只新增 scripts/device-selfcheck.sh 与 docs/github-push-checklist.md，可修改 docs/npc-build.md（仅追加「首次试运行」一节）。不改 npc/ 源码与 build-npc.sh。任务：

1. scripts/device-selfcheck.sh：设备端（macOS/Linux）部署前自检。用法 `sh scripts/device-selfcheck.sh <npc二进制路径> <wss地址> <密钥64hex> [观察秒数=8]`。逻辑：校验三参数格式（二进制存在可执行、密钥 64 位小写 hex）→ 以显式参数模式启动 `npc -ws <地址> -key <密钥> -target 127.0.0.1:9`（显式模式会打印 ready；target 用discard端口 9，不拨号）→ 在观察窗口内等到 ready 且进程仍存活则 PASS（中继可达且鉴权通过），进程退出或超时则 FAIL 并附 stderr 最后 5 行。结束清理子进程，退出码 0/1/2（参数错误）。本地验证：对 127.0.0.1:1 连接拒绝路径应 FAIL 且快速退出；ready 等待逻辑用本机回环假服务或直接以不可达地址验证 FAIL 分支（不联网）。日志输出到终端，不写文件。
2. docs/npc-build.md 追加「首次试运行」一节（≤15 行）：真实设备上先用显式参数模式（-ws -key -target）配合 device-selfcheck.sh 验证连通与鉴权，通过后再分发注入版二进制；Windows 设备无该脚本，按同逻辑手动观察 ready/进程存活性。
3. 新增 docs/github-push-checklist.md（≤40 行）：推送 GitHub 前需要人工替换/核对的占位符与决策清单——README.md 两处 Deploy Button 链接（<你的用户名>/nps-workers，若仓库名不同需同步）、docs/cloud-deploy.md 部署页 URL、README/cloud-deploy 中的 <中继域名>/<域名> 示例性质说明（示例可不改）、LICENSE 决策（未复用上游 nps 代码，许可由所有者定，未决定时仓库默认版权保留）、macos/build.sh 的 RELAY_HOST 需真实域名重编、ADMIN_KEY 生成与保存。逐项给出文件与行内标记。

测试日志放 build/pi/report。测试命令与退出码写入日志。
