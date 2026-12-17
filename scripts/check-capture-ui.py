"""Exercise actual AppKit pipe delivery, including failures before and after a valid line."""
import json
import select
import subprocess
from pathlib import Path

app = Path("build/NPS Management.app/Contents/MacOS/NPSManagement")
args = [app, "--local-capture", "--smoke-test"]
first = dict(device_id="1"*32, platform="darwin", architecture="arm64",
             reported_ms=1700000000000, observed_ms=1700000000001)
line = json.dumps(first).encode() + b"\n"


def check():
    with subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
        try:
            child.stdin.write(line)
            child.stdin.flush()
            if not select.select([child.stdout], [], [], 5)[0]:
                raise SystemExit("no live AppKit update before EOF")
            if child.stdout.readline().strip() != b"AppKit sample 1":
                raise SystemExit("first sample did not render")
            child.stdin.close()
            if child.wait(timeout=5) != 1:
                raise SystemExit("early EOF accepted")
        finally:
            if child.poll() is None:
                child.kill()
    for invalid in (line + line, line + b"{}\n", b"x" * 65537, b""):
        result = subprocess.run(args, input=invalid, capture_output=True, timeout=8)
        if result.returncode != 1 or b"FAIL: AppKit local capture" not in result.stdout:
            raise SystemExit("invalid stream was not cleanly rejected")
    print("PASS: AppKit update before EOF, early EOF, duplicate, invalid, oversized and empty streams")


if __name__ == "__main__":
    check()
