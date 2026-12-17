# 离线容量报告演练

P3-08 的本地汇总工具仅处理合成样本，不接入账户。生成的表格不能证明 C01～C07 已执行，也不应更新实际验收状态。

## 试用

将下面的虚构数据保存为 UTF-8 文件 `observations.csv`。保留表头和列顺序。

```csv
run,sample,workers,do_messages,do_requests,d1_reads,d1_writes,abnormal_exits,reconnects,do_gbs,cpu_ms,sync_ms
C06,s1,290,11520,656,3,2,1,0,0.1,2,10
C06,s2,1,0,2,7,4,0,4,0.2,8,1
C02,s1,220,0,48,1,1,0,0,3,1,20
```

从项目根目录运行以下命令，输出 Markdown 到终端。

```sh
python3 -B scripts/capacity_report.py < observations.csv
python3 -B -m unittest discover -s cloud/tests -p test_capacity_report.py -v
```

示例中 C06 的 Workers 请求共 291 次，减去整轮预测 292.8 得到 −1.8。空缺的 C07 仍显示未测。

## 统计约定

每份文件每轮只包含一次演练，重测请另存一份。最多十万行数据。所有数值可留空，实测为零时明确填 0。整数部分最多 16 位，允许小数的字段最多 6 位小数。负数、重复样本、错误列数和无效数字均使整份输入失败。

| 字段 | 含义 |
|---|---|
| run | [整轮预测表](verification-02.md)中的 C01～C07。C07 按 48 小时，其余按 24 小时 |
| sample | 轮内唯一编号，1～48 位英文字母、数字、下划线或短横线 |
| workers、do_messages、do_requests | Workers 请求、DO 入站应用消息、DO 计费请求的整数增量，分别与对应整轮预测比较 |
| d1_reads、d1_writes | D1 读取及写入的整数行数增量 |
| abnormal_exits、reconnects | 异常退出及重连次数增量，整数 |
| do_gbs | DO 计费时长增量，GB-s，可含小数 |
| cpu_ms、sync_ms | 单次 CPU 和同步延迟样本，毫秒，可含小数，不能填写预先汇总的分位数 |

累计指标各行对应互不重叠的增量，禁止重复使用累计仪表读数。任一行该列留空，整轮该项与对应偏差显示未测。分位数只使用有值的样本，按升序排列后取第 ⌈0.95 × 有效样本数⌉ 项，同时显示有效数和总行数。没有有效样本时显示未测。脚本无法验证样本是否覆盖完整观测窗口，整轮偏差仅供演练。
