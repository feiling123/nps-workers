# 第四轮验证 · macOS 本地资料

2026-12-16 · [操作说明](../macos/README.md) · [任务清单](../DEVELOPMENT_PLAN.md)

## 交付与范围

本轮补充 P1-04、P1-06、P1-08 和 P4-01 的本地能力。笔记使用独立 UUID，不和模拟清单或 NPC 身份绑定。没有接入真实注册、跨端密钥恢复或管理员认证，四项任务仍在进行中。

[原生编辑窗口](../macos/Editor.swift)负责增删改查与离开提示。[本地存储](../macos/NotesStore.swift)使用 Apple [CryptoKit AES.GCM](https://developer.apple.com/documentation/cryptokit/aes/gcm) 对整个笔记文件进行认证加密，使用 [Keychain Services](https://developer.apple.com/documentation/security/keychain-services) 保存本应用的随机密钥。保存时检查文件版本并在同目录原子替换。[备份界面](../macos/ArchiveUI.swift)只处理本机加密副本。密钥丢失时不能恢复。

## 实际检查

- `GOPROXY=off make verify` 通过，包含原有 Go、Python、Worker、页面测试和新增 Swift 存储测试。macOS arm64 应用包已重新生成，本地签名与静态资源比对通过。
- [存储回归测试](../macos/tests/StoreTests.swift)涵盖从空库开始、关闭后重新读取、改名保留 ID、旧版本拒写、重复 ID、错误密钥、缺失密钥、备份不覆盖、密文篡改、删除和恢复。
- 原子替换后文件长度变化时，旧 URL 缓存曾导致加载失败。改为检查打开的文件描述符，变长和变短的记录现在均可读取。
- 恢复演练包括本地文件损坏、零长度文件、归档损坏和恢复确认后文件改变。验证原件保留、副本内容一致、恢复失败不改动当前文件。
- 最终应用以 `--smoke-test` 运行通过。隐藏的 AppKit 控件完成新建、筛选、改名与保存，WKWebView 完成原有清单和账户演示检查。

## 未验证

临时存储测试使用隔离密钥。没有使用用户真实钥匙串、真实笔记或实际选择文件面板。没有执行开发者签名、公证、跨机器恢复或云端联调。当前 16 项完成计数不因局部实现增加。
