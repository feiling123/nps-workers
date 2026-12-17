"""R06：--local-sample 单次前台运行的本地回归。

接受一个已编译离线工具路径，用标准库验证：恰好 4 行 JSON、四行共用
同一 32 位小写十六进制 ID、平台与架构与真实主机一致、reported_ms
递增、自然退出；混用 -id 或多余参数时不得产生 stdout 输出。
每次调用设超时避免挂起，全部通过输出 ok。不联网，不读写共享 build 文件。
"""
import json
import platform
import subprocess
import sys
import time

TIMEOUT_SECONDS = 30
SAMPLE_COUNT = 4
FIELDS = {"device_id", "platform", "architecture", "reported_ms"}
ARCHITECTURES = {"arm64": "arm64", "aarch64": "arm64", "x86_64": "amd64", "amd64": "amd64", "i386": "386"}
HEX = set("0123456789abcdef")


def fail(message):
    print(f"test-local-sample: {message}", file=sys.stderr)
    sys.exit(1)


def run_tool(binary, args):
    try:
        return subprocess.run(
            [binary, *args],
            capture_output=True,
            text=True,
            timeout=TIMEOUT_SECONDS,
            check=False,
        )
    except subprocess.TimeoutExpired:
        fail("运行超时，疑似挂起")
    except OSError:
        fail("无法运行离线工具")


def expected_system():
    if sys.platform.startswith("darwin"):
        return "darwin"
    if sys.platform.startswith("linux"):
        return "linux"
    if sys.platform.startswith("win"):
        return "windows"
    return sys.platform


def expected_arch():
    machine = platform.machine().lower()
    return ARCHITECTURES.get(machine, machine)


def check_sample(binary):
    result = run_tool(binary, ["--local-sample"])
    if result.returncode != 0:
        fail(f"应自然退出 0，得到 {result.returncode}")
    if result.stderr:
        fail("成功运行 stderr 应为空")
    lines = result.stdout.splitlines()
    if len(lines) != SAMPLE_COUNT:
        fail(f"应恰好输出 {SAMPLE_COUNT} 行，得到 {len(lines)}")
    system, arch = expected_system(), expected_arch()
    now = int(time.time() * 1000)
    identifier = None
    stamps = []
    for index, line in enumerate(lines, 1):
        try:
            entry = json.loads(line)
        except ValueError:
            fail(f"第 {index} 行不是合法 JSON")
        if not isinstance(entry, dict) or set(entry) != FIELDS:
            fail(f"第 {index} 行字段不符")
        if identifier is None:
            identifier = entry["device_id"]
        elif entry["device_id"] != identifier:
            fail("四行应共用同一 ID")
        if not isinstance(identifier, str) or len(identifier) != 32 or set(identifier) - HEX:
            fail("ID 不是 32 位小写十六进制")
        if entry["platform"] != system:
            fail(f"第 {index} 行 platform 与真实主机不符")
        if entry["architecture"] != arch:
            fail(f"第 {index} 行 architecture 与真实主机不符")
        ms = entry["reported_ms"]
        if not isinstance(ms, int) or isinstance(ms, bool) or not 0 < ms <= now:
            fail(f"第 {index} 行 reported_ms 非法")
        stamps.append(ms)
    if any(later <= earlier for earlier, later in zip(stamps, stamps[1:])):
        fail("reported_ms 应递增")


def check_rejected(binary, args):
    result = run_tool(binary, args)
    if result.returncode == 0:
        fail(f"{args} 应以非零码退出")
    if result.stdout:
        fail(f"{args} 不应产生输出")


def main():
    if len(sys.argv) != 2:
        fail("用法 python3 -B scripts/test-local-sample.py <已编译离线工具路径>")
    binary = sys.argv[1]
    check_sample(binary)
    for args in (
        ["--local-sample", "-id", "0" * 32],
        ["-id", "0" * 32, "--local-sample"],
        ["--local-sample", "extra"],
        ["--local-sample=1"],
        ["--local-sample", "--local-sample"],
    ):
        check_rejected(binary, args)
    print("ok")


if __name__ == "__main__":
    main()
