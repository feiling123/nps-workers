"""Check the real configuration generator in isolation, up to the first bundle check."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

with tempfile.TemporaryDirectory() as folder:
    root = Path(folder)
    (root / "macos").mkdir()
    (root / "build").mkdir()
    (root / "build/dashboard.html").write_text('<html lang="zh-CN">')
    script = root / "macos/build.sh"
    shutil.copyfile("macos/build.sh", script)
    # Stop before compiling. The actual AppKit build runs separately in make verify.
    stub = root / "plutil"
    stub.write_text("#!/bin/sh\nexit 73\n")
    stub.chmod(0o700)
    config = root / "build/relay-config/RelayConfig.swift"

    def run(**args):
        env = {k: v for k, v in os.environ.items() if k == "LANG" or k.startswith("LC_")}
        env.update(PATH=str(root) + os.pathsep + os.environ["PATH"], **args)
        return subprocess.run(["sh", script], env=env, capture_output=True, text=True, timeout=10)

    for invalid in [
        {"RELAY_HOST": 'invalid"MARKER'}, {"RELAY_HOST": "a\nMARKER"},
        {"RELAY_HOST": "256.1.2.3"}, {"RELAY_HOST": "bad..host"},
        {"RELAY_PORT": "0"}, {"RELAY_PORT": "65536"}, {"RELAY_PORT": "4MARKER"},
        {"RELAY_TLS": "MARKER"}, {"RELAY_HOST": "example.invalid", "RELAY_TLS": "false"},
    ]:
        test = run(**invalid)
        assert test.returncode == 1 and "RELAY_" in test.stderr and "MARKER" not in test.stderr
        assert not config.exists()

    for args, host, port, tls in [
        ({}, "127.0.0.1", 443, "false"),
        ({"RELAY_HOST": "example.invalid", "RELAY_PORT": "65535"}, "example.invalid", 65535, "true"),
        ({"RELAY_HOST": "localhost", "RELAY_PORT": "1"}, "localhost", 1, "false"),
        ({"RELAY_HOST": "::1", "RELAY_TLS": "true"}, "::1", 443, "true"),
    ]:
        assert run(**args).returncode == 73, args
        contents = config.read_text()
        assert f'static let host = "{host}"' in contents
        assert f'static let port: UInt16 = {port}' in contents
        assert f'static let tls = {tls}' in contents
        assert contents.rstrip().endswith('}')
print("PASS: macOS configuration generation and invalid input handling (13 cases)")
