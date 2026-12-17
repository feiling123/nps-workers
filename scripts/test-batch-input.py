"""scripts/batch-input.py 的自动失败回归（R04）。

用标准库 unittest 和临时文件里的模拟报告程序驱动生成器：
正常 30 条走通；中途非零退出、返回错 ID、意外字段、非法时间、
损坏 JSON、无效 UTF-8、platform 为数组时全部拒绝——stdout 无
部分输出、stderr 单行简短且不回显输入、无 traceback。
只模拟运行本机工具，不调用真实 NPC，不联网，不写共享文件。
"""
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest

GENERATOR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "batch-input.py")
FIELDS = {"device_id", "platform", "architecture", "reported_ms"}

# 模拟离线报告程序：按 -id 原样返回合法单行报告。
GOOD = (
    "import json, sys, time\n"
    'print(json.dumps({"device_id": sys.argv[sys.argv.index("-id") + 1],'
    ' "platform": "darwin", "architecture": "arm64",'
    ' "reported_ms": int(time.time() * 1000)}))\n'
)


class GeneratorTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = folder.name

    def install(self, name, code):
        path = os.path.join(self.folder, name)
        with open(path, "w", encoding="utf-8") as fh:
            fh.write("#!/usr/bin/env python3\n" + code)
        os.chmod(path, 0o755)
        return path

    def run_generator(self, binary):
        return subprocess.run(
            [sys.executable, "-B", GENERATOR, binary],
            capture_output=True,
            encoding="utf-8",
            timeout=120,
        )

    def assert_rejected(self, binary, markers=()):
        """失败契约：退出码 1、stdout 为空、stderr 单行简短、不回显输入、无 traceback。"""
        result = self.run_generator(binary)
        self.assertEqual(result.returncode, 1, f"stderr={result.stderr!r}")
        self.assertEqual(result.stdout, "")
        msg = result.stderr
        self.assertTrue(
            msg.startswith("batch-input: ") and msg.endswith("\n") and msg.count("\n") == 1,
            f"stderr 不简短: {msg!r}",
        )
        self.assertNotIn("Traceback", msg)
        self.assertNotIn("0" * 28, msg)  # 请求的 ID 一律不回显
        for marker in markers:
            self.assertNotIn(marker, msg)

    def test_normal_30_entries(self):
        binary = self.install("good.py", GOOD)
        result = self.run_generator(binary)
        self.assertEqual(result.returncode, 0, f"stderr={result.stderr!r}")
        self.assertEqual(result.stderr, "")
        data = json.loads(result.stdout)
        self.assertEqual(len(data), 30)
        self.assertEqual(
            [e["device_id"] for e in data],
            [format(i, "032x") for i in range(1, 31)],
        )
        now = int(time.time() * 1000)
        stamps = []
        for entry in data:
            self.assertEqual(set(entry), FIELDS)
            self.assertEqual((entry["platform"], entry["architecture"]), ("darwin", "arm64"))
            self.assertIsInstance(entry["reported_ms"], int)
            self.assertGreater(entry["reported_ms"], 1)
            self.assertLessEqual(entry["reported_ms"], now)
            stamps.append(entry["reported_ms"])
        self.assertEqual(stamps, sorted(stamps))

    def test_midrun_nonzero_exit(self):
        # 前 17 份正常，第 18 份非零退出并携带原始数据，不得产生部分 stdout。
        binary = self.install(
            "midrun.py",
            "import json, os, sys, time\n"
            "state = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'midrun.txt')\n"
            "count = int(open(state).read()) if os.path.exists(state) else 0\n"
            "open(state, 'w').write(str(count + 1))\n"
            "if count < 17:\n"
            "    print(json.dumps({'device_id': sys.argv[sys.argv.index('-id') + 1],"
            " 'platform': 'darwin', 'architecture': 'arm64',"
            " 'reported_ms': int(time.time() * 1000)}))\n"
            "else:\n"
            "    print('raw-midrun-data')\n"
            "    sys.exit(1)\n",
        )
        self.assert_rejected(binary, ["raw-midrun-data"])

    def test_wrong_id(self):
        binary = self.install(
            "wrongid.py",
            "import json, sys, time\n"
            'print(json.dumps({"device_id": "e" * 32, "platform": "darwin",'
            ' "architecture": "arm64", "reported_ms": int(time.time() * 1000)}))\n',
        )
        self.assert_rejected(binary, ["e" * 32])

    def test_unexpected_field(self):
        binary = self.install(
            "extra.py",
            GOOD.replace(
                '"reported_ms": int(time.time() * 1000)}))',
                '"reported_ms": int(time.time() * 1000),'
                ' "note": "raw-extra-field"}))',
            ),
        )
        self.assert_rejected(binary, ["raw-extra-field"])

    def test_invalid_time(self):
        for label, expression in (
            ("zero", "0"),
            ("one", "1"),
            ("future", "int(time.time() * 1000) + 10**9"),
        ):
            with self.subTest(time=label):
                binary = self.install(
                    "badtime.py",
                    GOOD.replace("int(time.time() * 1000)", expression),
                )
                self.assert_rejected(binary)

    def test_corrupted_json(self):
        binary = self.install("corrupt.py", "print('raw-corrupt-data')\n")
        self.assert_rejected(binary, ["raw-corrupt-data"])

    def test_invalid_utf8(self):
        binary = self.install(
            "badutf8.py",
            "import sys\nsys.stdout.buffer.write(b'\\xff\\xfe raw-utf8-data\\n')\n",
        )
        self.assert_rejected(binary)

    def test_platform_array(self):
        binary = self.install(
            "platarr.py",
            GOOD.replace('"platform": "darwin"', '"platform": ["darwin"]'),
        )
        self.assert_rejected(binary)


if __name__ == "__main__":
    unittest.main()
