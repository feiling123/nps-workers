只修改 macos/ 下文件与 macos/build.sh。**前置：R12J 已收口**（协调者派发时确认）。任务：

1. 删除 Swift 文件：NotesStore.swift、Editor.swift、ArchiveUI.swift、StatusView.swift、StatusSnapshot.swift、LocalCapture.swift、CaptureWindow.swift、Presence.swift、PresenceFilter.swift、PresenceWindow.swift、Asset.swift、AssetImport.swift、SignedInventory.swift、Recovery.swift、ToolExport.swift（SecItem 封装先抽取为 macos/KeychainStore.swift 保留，R12J 钥匙串功能依赖它；ToolExport 与 OfflineTools 打包一并删除）。
2. Main.swift：删除对应菜单项（⌘N/⌘O/导出/恢复/恢复包/离线清单/采集/监测入口与 show 方法、相关 smoke 分支）；--check-local-report/--check-batch-pair/--presence/--capture 参数路径删除；保留 --smoke-test/--local-admin/--proxy 等在用路径。
3. macos/build.sh：编译清单同步删文件；删除 OfflineTools 打包段与 inventory-build.py 调用；冒烟断言更新。
4. --smoke-test 重写：仅保留 管理主窗口（空态+桩连接+刷新）、代理三配置（R12J 后语义）、钥匙串检查（若 R12J 有冒烟项）；删除 ToolExport/StatusView/InventoryEditor 断言。
5. tests/：删除 StoreTests、SnapshotTests、BatchTests、CaptureTests、PresenceTests、PresenceFilterTests、AssetTests、RecoveryTests、SignedInventoryTests、AdminSnapshotTests 之外按实际保留（Admin 相关与代理相关测试全保留）；MultiProxyTests/ProxyLifecycleTests/RelayEndToEndTests 不动。
6. 冒烟与 admin-client-check --window-test、make proxy-check 必须全过（协调者跑 local-acceptance 新链）。

纪律：禁止 @State 宏；`$VAR` 后全角标点用 `${VAR}`。测试日志放 build/pi/mac。
