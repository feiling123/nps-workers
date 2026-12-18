# R13G 自有设备的网络信息
仅处理已授权的自有设备管理界面和本地模拟数据。只用 read/edit/write，禁止命令、网络、任何凭据、build/、wrangler.jsonc、部署、提交及修改范围之外的文件。各自在 coordination/R13G/reports/角色名.md 写简短中文交接。协调者统筹编译和验证。
契约：GET 设备列表带 X-NPS-Device-Network: 1 才可能出现可选字段 npc_network (缺失/null 或对象)，键 ip 必填字符串，country 可选两位大写国家码、region/city/organization 可选字符串、asn 可选正整数。Swift 使用 AdminSnapshot.Device 的 var npc_network: Network? = nil 与 AdminSnapshot.Network，字段同名，asn 为 Int?。既有构造器保持可用。
