"""Print or verify SHA-256 for the two local preview outputs of make check."""
import argparse
import hashlib
import json
from pathlib import Path
import sys


BUILD = Path(__file__).resolve().parents[1] / "build"
ARTIFACTS = ("agent-preview", "dashboard.html")


def manifest(build):
    if build.is_symlink() or not build.is_dir():
        raise ValueError("missing or linked build directory")
    lines = []
    for name in ARTIFACTS:
        path = build / name
        if path.is_symlink() or not path.is_file() or path.stat().st_size == 0:
            raise ValueError(f"missing, linked, empty or non-file artifact: {name}")
        digest = hashlib.sha256()
        with path.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(chunk)
        lines.append(f"{digest.hexdigest()}  {name}\n")
    return "".join(lines)


def check_worker_metadata(folder):
    """Detect changes to the reviewed lockfile metadata, not package contents."""
    meta = json.loads((folder / "package.json").read_text(encoding="utf-8"))
    lock = json.loads((folder / "package-lock.json").read_text(encoding="utf-8"))
    expected_lock = "0b976bc1457f51caff4c9bf9a50a0dda3c3b8f9b64e13f4a973962564286e6e4"
    digest = hashlib.sha256(json.dumps(lock, sort_keys=True).encode()).hexdigest()
    if digest != expected_lock:
        raise ValueError("review updated Worker lockfile")
    for group in ("dependencies", "devDependencies", "optionalDependencies", "peerDependencies"):
        if meta.get(group) != lock["packages"][""].get(group):
            raise ValueError("Worker dependencies inconsistent with lockfile")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--worker-metadata", action="store_true",
                       help="compare Worker dependency metadata to the reviewed baseline")
    modes.add_argument("--verify", action="store_true",
                        help="compare against a complete manifest from standard input")
    args = parser.parse_args()
    try:
        if args.worker_metadata:
            check_worker_metadata(BUILD.parent / "cloud" / "worker")
            print("Worker dependency metadata matches reviewed baseline.")
            return 0
        current = manifest(BUILD)
        if args.verify:
            # Manifest contents never determine which files are read.
            if sys.stdin.read(len(current) + 1) != current:
                raise ValueError("SHA-256 manifest mismatch")
            print("Local preview checksums match.")
        else:
            sys.stdout.write(current)
    except (OSError, ValueError, KeyError, TypeError) as error:
        print(f"Preview check failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
