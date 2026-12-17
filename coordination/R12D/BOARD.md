# R12D · GitHub 发布与部署交付准备

上轮 [R12C](../R12C/RESULT.md) 本地通过。所有者已建立 git 基线，计划：推送 GitHub → Deploy Button 部署 Cloudflare → 编译 macOS 端与 NPC 端。本批次只做发布前的本地准备与验证，不联网、不部署、不提交 Git。只使用合成数据与示例域名（*.example.workers.dev、*.invalid）。禁止在文档或测试中写入真实密钥、账户名或仓库地址。

- [nps-mac](mac.md) 云端 E2E 脚本复核与 macOS 交付说明
- [nps-worker](worker.md) 云部署文档（Deploy Button / ADMIN_KEY / 验收）
- [nps-report](report.md) NPC 六平台交叉编译验证与设备端说明

协调者负责集成、运行 `GOPROXY=off make local-acceptance`、git 提交与后续真实部署。
