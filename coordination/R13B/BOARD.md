# R13B · 多 NPC 独立本机端口
只操作本人卡指定文件和本批 reports/角色.md，不碰其他文件（保留 R13A 未提交改动）。严格使用 read/edit/write，禁止部署、联网、安装、读取凭证、git 操作、调用其他 Agent。协调者统一跑测试。按 coordination/README.md 格式写 8 行以内报告，未执行须注明。完成后终端只给一行结论。
目标为同一 Mac 同时连接三个已授权设备。127.0.0.1:1080/1081/1082 分别映射 NPC-A/B/C，独立启停及回收。每台保持现有固定 -target，不做动态目的地、不改 Worker/NPC 生产逻辑、不新增常驻服务。仅回环测试与合成凭证。
- mac 负责 LoopbackProxy 固定端口与回归。
- worker 负责本地三台 Node 集成测试驱动。
- report 负责使用文档及模型测试。
- Codex 负责 Swift 模型、AppKit/SwiftUI 窗口、Swift 三台集成测试件、构建、验收。
