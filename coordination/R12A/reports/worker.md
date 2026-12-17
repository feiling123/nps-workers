# worker · 协调复核
nps-worker 补齐监测清单校验和内存 SQLite 用例。首轮 1 项失败，原因是 DatabaseSync 返回的行对象原型与测试期望不一致。退回后改为复制行的可枚举字段，再进行严格比较。
协调者复测 `node --test cloud/local/presence-worker.test.mjs`，23 项通过。另用 Miniflare 验证真实本地 D1 适配器及撤销后上报被拒。
