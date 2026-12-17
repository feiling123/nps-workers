只新增 macos/tests/AdminAuditTests.swift，@main 可独立编译，调用 try AdminAudit.parse(Data(...)) ，访问 .events[0].action 等 snake_case 属性，按看板构造测试。覆盖空列表、合法历史、50/51、30天、排序、时间范围、枚举、坏ID、泄露额外字段整批拒绝。简洁即可。
