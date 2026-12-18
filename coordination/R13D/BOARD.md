# R13D 防御性修复
基线 86b66d3。三人均只读写本角色卡限定文件及 coordination/R13D/reports/角色.md。仅用本地 read/edit/write，不执行命令、不联网、不部署、不改 git、不读真实凭证。不得修改转发、目标处理、存活时长、重连、持久化、隐蔽性、鉴权算法等行为。只做拒绝不兼容端或资源限制。协调者负责检查和测试。
BUG-04 的严格兼容条件为握手 JSON 的 challenge、response、welcome 三步都必须有字符串 protocol 等于 "nps/2"。任一缺失、错误、旧版本均拒绝，不降级。denied 仍允许无 protocol。HMAC 不变。Worker 发现 response 的版本不匹配时只拒绝该未认证连接，回 {"type":"denied","reason":"incompatible"} 后关闭。角色及其余字段沿用现有值。
