"""Confirm that the Swift batch checker actually rejects mismatched local fixtures."""
import json
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

build = Path(__file__).resolve().parents[1] / "build"
source = build / "batch-input.json"
good = build / "batch-output.json"
checker = build / "batch-tests"


def check(path, label, valid=False):
    result = subprocess.run([checker, source, path], capture_output=True, timeout=10)
    if valid:
        if result.returncode:
            raise SystemExit("valid batch rejected")
    elif result.returncode <= 0 or not (result.stderr or result.stdout):
        raise SystemExit(f"{label}: expected a diagnostic and a clean nonzero exit")


def main():
    check(good, "control", valid=True)
    with TemporaryDirectory(dir=build) as folder:
        path = Path(folder) / "changed.json"
        for case in ("short", "reordered", "duplicate", "extra", "timestamp", "wrong ID", "invalid JSON"):
            rows = json.loads(good.read_bytes())
            if case == "short":
                rows.pop()
            elif case == "reordered":
                rows.reverse()
            elif case == "duplicate":
                rows[1] = rows[0]
            elif case == "extra":
                rows[0]["after"]["unexpected"] = True
            elif case == "timestamp":
                rows[0]["after"]["reported_ms"] -= 1
            elif case == "wrong ID":
                rows[0]["after"]["device_id"] = rows[1]["after"]["device_id"]
            path.write_text("[" if case == "invalid JSON" else json.dumps(rows), encoding="utf-8")
            check(path, case)
    # Save a verified pair for the native AppKit smoke test.
    pair = json.loads(good.read_bytes())[0]
    for key in ("before", "after"):
        (build / f"batch-{key}.json").write_text(json.dumps(pair[key]), encoding="utf-8")
    print("PASS: batch control and 7 invalid fixtures")


if __name__ == "__main__":
    main()
