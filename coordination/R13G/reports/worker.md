批次 R13G / worker
状态 DONE
改动 docs/admin-management.md、macos/README.md
结果 前者新增「设备网络信息」节：npc_network 仅随请求头 X-NPS-Device-Network: 1 出现（对象/缺失/null），契约 ip 必填字符串、country 两位大写国家码、region/city/organization 字符串、asn 正整数，缺失按无数据且旧客户端与既有构造器不受影响；仅已认证自有 NPC 的 Cloudflare 入口元数据、授权且启用才返回、只存最后一条、离线保留、再次成功连接整条替换、缺失不显示过期信息、删除/轮换清除；不含历史与精准位置、VPN/NAT 反映出口、地区可缺省、不查第三方、不改变代理行为。后者主窗口段后新增对应的应用侧使用与隐私说明（可选展示、字段含义、替换/清除时机、缺失按无信息处理）
测试 未执行（纯文档，无代码改动）
边界 未触碰代码、请求头实现与 UI 细节属 mac/worker 代码卡；未读 build/、凭据或配置
阻塞 无
