只改 cloud/worker/index.ts 和 cloud/worker/test/worker.test.mjs。检查只读报告接口是否可能输出格式非法的时间、缺失信息或多余字段。补充数据质量测试，确保错误不泄漏原始数据；既有鉴权与只读限制不得放宽。不改迁移，不添加任何写入或设备通信路由。运行 make worker-check。
