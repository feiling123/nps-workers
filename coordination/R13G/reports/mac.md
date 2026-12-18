批次 R13G / mac
状态 DONE
改动 macos/AdminSnapshot.swift、macos/tests/AdminSnapshotTests.swift
结果 Device 新增 var npc_network: Network?（旧构造器与旧响应兼容，缺失/null 均为 nil），Network 字段同名（asn 为 Int?）；解析层新增网络键集合拒未定义键，校验 ip 须合法 IPv4/IPv6（inet_pton）、country 两位大写、region/city ≤128 标量、organization ≤256 标量且无控制字符、asn 1..4294967295；新增正反例测试各覆盖全字段/最小/null/旧响应/边界与未定义键、非法地址、非法国家码、控制字符、超长、asn 越界
测试 未执行（协调者编译验证：本文件与 macos/AdminSnapshot.swift 合编运行）
边界 未做显示与 API 改动；可选字段空串未设下限（卡片仅限长上限）
阻塞 无
