# R08 本地交付记录

[mac](reports/mac.md)、[worker](reports/worker.md)、[report](reports/report.md) 均已核对。完整复测命令为 GOPROXY=off make local-acceptance，退出码 0。日志在 build/pi/R08/acceptance.log。离线恢复检查 17 项通过，另有两份隔离存储的不同密钥迁移测试。3 份锁文件共 221 条依赖记录，完整性元数据和许可字段检查没有标记异常。此检查不覆盖第三方授权判断或下载包内容。

[构建清单](manifest.json) 包含 go.mod 和离线工具非测试 Go 源码的组合摘要、工具链与 4 个二进制摘要。所有目标 CGO_ENABLED=0，不含预置设备密钥。macOS arm64 为本机临时签名且实际运行，macOS amd64 未签名，Linux arm64 与 amd64 为静态 ELF。后三个仅核对元数据和文件架构。

macOS arm64 应用的[压缩包校验值](NPS-Management-macOS-arm64-R08.sha256)已保存。解压副本通过 codesign --verify --deep --strict 和内置工具、AppKit、WebKit 自检。未用开发者证书签名或公证，没有发布。未手工点击导入、恢复面板，测试数据使用隔离密钥，没有访问真实钥匙串、第二台 Mac 或 Cloudflare 线上环境。
