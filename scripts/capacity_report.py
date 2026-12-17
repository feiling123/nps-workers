"""Generate a synthetic C01–C07 Markdown capacity report from local CSV on stdin."""
import csv
from decimal import Decimal
import re
import sys

# Whole-run Workers requests, DO messages, DO billed requests. See verification-02.
FORECAST = {
    "C01": ("228", 7200, 428),
    "C02": ("220", 0, 48),
    "C03": ("223.2", 2880, 200),
    "C04": ("328", 43200, 2328),
    "C05": ("280", 0, 48),
    "C06": ("292.8", 11520, 656),
    "C07": ("585.6", 23040, 1312),
}
COUNTS = ("workers", "do_messages", "do_requests", "d1_reads", "d1_writes",
          "abnormal_exits", "reconnects")
SAMPLES = ("cpu_ms", "sync_ms")
HEADER = ("run", "sample", *COUNTS, "do_gbs", *SAMPLES)
MISSING = "未测"


def load(stream):
    reader = csv.reader(stream, strict=True)
    if tuple(next(reader, [])) != HEADER:
        raise ValueError("表头不匹配，请参考 docs/capacity-report.md")
    runs = {key: [] for key in FORECAST}
    seen = set()
    for line, fields in enumerate(reader, 2):
        if len(fields) != len(HEADER) or line > 100001:
            raise ValueError(f"第 {line} 条记录列数不符或超过十万行")
        run, sample = fields[:2]
        if run not in runs or not re.fullmatch(r"[A-Za-z0-9_-]{1,48}", sample):
            raise ValueError(f"第 {line} 条记录轮次或样本编号无效")
        if (run, sample) in seen:
            raise ValueError(f"第 {line} 条记录样本重复")
        seen.add((run, sample))
        row = {}
        for key, raw in zip(HEADER[2:], fields[2:]):
            if not raw:
                row[key] = None
                continue
            pattern = r"[0-9]{1,16}" if key in COUNTS else r"[0-9]{1,16}(?:\.[0-9]{1,6})?"
            if not re.fullmatch(pattern, raw):
                raise ValueError(f"第 {line} 条记录 {key} 数值无效")
            row[key] = Decimal(raw)
        runs[run].append(row)
    return runs


def total(rows, key):
    values = [row[key] for row in rows]
    if not values or None in values:
        return None
    return sum(values)


def p95(rows, key):
    values = sorted(row[key] for row in rows if row[key] is not None)
    if not values:
        return MISSING
    rank = (95 * len(values) + 99) // 100
    return f"{values[rank - 1]:f} ({len(values)}/{len(rows)})"


def display(value):
    return MISSING if value is None else format(value, "f")


def report(stream):
    runs = load(stream)
    lines = [
        "# 容量汇总演示（仅合成样本）",
        "",
        "未进行云端实测，不能作为验收结果。P95 后括号为有效样本数/总行数。累计量缺任一行即标为未测。",
        "",
        "| 轮次 | 行数 | CPU P95 ms | 同步 P95 ms | DO GB-s | D1 读行 | D1 写行 | 异常退出 | 重连 |",
        "|---|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]
    for run, rows in runs.items():
        cells = [run, str(len(rows)), *(p95(rows, key) for key in SAMPLES)]
        cells.extend(display(total(rows, key)) for key in ("do_gbs", *COUNTS[3:]))
        lines.append("| " + " | ".join(cells) + " |")
    lines.extend([
        "",
        "## 整轮预测对照",
        "",
        "| 轮次 | 指标 | 预测 | 合成观测 | 观测减预测 |",
        "|---|---|---:|---:|---:|",
    ])
    for run, rows in runs.items():
        for key, predicted in zip(COUNTS[:3], FORECAST[run]):
            observed = total(rows, key)
            delta = None if observed is None else observed - Decimal(predicted)
            lines.append(f"| {run} | {key} | {predicted} | {display(observed)} | {display(delta)} |")
    return "\n".join(lines)


if __name__ == "__main__":
    try:
        print(report(sys.stdin))
    except (csv.Error, ValueError, OSError) as error:
        sys.exit(f"容量汇总失败：{error}")
