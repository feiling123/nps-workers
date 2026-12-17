"""生成本轮 30 份合成离线库存报告（R03 批量测试输入）。

逐个调用已编译的本地离线报告程序，ID 为整数 1..30 各自格式化的
32 位小写十六进制，顺序递增。每次调用独立设超时，不经过 shell。
核验每条输出的四个字段、平台架构、ID 与时间后汇总为 JSON 数组：
全部成功才向 stdout 输出；任一失败则 stdout 为空，stderr 仅一行
简短原因，不回显任何原始输出数据。仅使用 Python 标准库。
"""
import argparse
import json
import subprocess
import sys
import time

COUNT = 30
TIMEOUT_SECONDS = 10
FIELDS = frozenset(("device_id", "platform", "architecture", "reported_ms"))
PLATFORMS = frozenset(("darwin", "linux", "windows"))
ARCHITECTURES = frozenset(("arm64", "amd64"))


def fail(message):
    """以退出码 1 结束：stdout 不写任何内容，stderr 只留一行简短原因。"""
    print(f"batch-input: {message}", file=sys.stderr)
    sys.exit(1)


def collect(binary):
    """顺序调用报告程序 30 次并逐条校验，全部通过才返回报告列表。"""
    reports = []
    platform = None
    architecture = None
    previous_ms = 0
    for index in range(1, COUNT + 1):
        device_id = format(index, "032x")
        try:
            completed = subprocess.run(
                [binary, "-id", device_id],
                capture_output=True,
                text=True,
                timeout=TIMEOUT_SECONDS,
                check=False,
            )
        except subprocess.TimeoutExpired:
            fail(f"第 {index} 份调用超时")
        except UnicodeError:
            fail(f"第 {index} 份输出编码非法")
        except OSError:
            fail("无法运行报告程序")
        if completed.returncode != 0:
            fail(f"第 {index} 份报告程序退出码非零")
        if completed.stderr:
            fail(f"第 {index} 份报告程序 stderr 非空")
        stdout = completed.stdout
        if not stdout.endswith("\n") or stdout.count("\n") != 1:
            fail(f"第 {index} 份不是单行 JSON")
        try:
            entry = json.loads(stdout)
        except ValueError:
            fail(f"第 {index} 份输出不是合法 JSON")
        if not isinstance(entry, dict) or set(entry) != FIELDS:
            fail(f"第 {index} 份字段不是约定的四个")
        if entry["device_id"] != device_id:
            fail(f"第 {index} 份 device_id 与请求不符")
        if not isinstance(entry["platform"], str) or entry["platform"] not in PLATFORMS:
            fail(f"第 {index} 份 platform 取值非法")
        if not isinstance(entry["architecture"], str) or entry["architecture"] not in ARCHITECTURES:
            fail(f"第 {index} 份 architecture 取值非法")
        if platform is None:
            platform = entry["platform"]
            architecture = entry["architecture"]
        elif entry["platform"] != platform or entry["architecture"] != architecture:
            fail(f"第 {index} 份平台架构与前面不一致")
        reported_ms = entry["reported_ms"]
        if not isinstance(reported_ms, int) or isinstance(reported_ms, bool):
            fail(f"第 {index} 份 reported_ms 不是整数")
        if not 1 < reported_ms <= int(time.time() * 1000):
            fail(f"第 {index} 份 reported_ms 超出本地时间范围")
        if reported_ms < previous_ms:
            fail(f"第 {index} 份 reported_ms 早于上一份")
        previous_ms = reported_ms
        reports.append(entry)
    return reports


def main():
    parser = argparse.ArgumentParser(
        description="顺序调用本地离线报告程序 30 次并输出校验后的 JSON 数组",
    )
    parser.add_argument("report", help="已编译本地离线报告程序路径")
    args = parser.parse_args()
    sys.stdout.write(json.dumps(collect(args.report), indent=2) + "\n")


if __name__ == "__main__":
    main()
