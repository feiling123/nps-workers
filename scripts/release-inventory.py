#!/usr/bin/env python3
"""Offline third-party dependency inventory for the cloud packages.

Reads only the local package-lock.json files under cloud/ — never node_modules
and never the network — and prints a Markdown inventory of every third-party
entry by lock path, name, version and license. Entries with a missing license,
missing integrity value, non-standard source or missing version are marked for
manual review. Resolved addresses, integrity values and anything token-like
are never echoed. The listing is informational only, not a legal conclusion.
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STANDARD_SOURCE = "https://registry.npmjs.org/"
FLAGS = ("missing license", "missing integrity value", "non-standard source", "missing version")


def text(entry, key):
    value = entry.get(key)
    return value.strip() if isinstance(value, str) else ""


def review(entry):
    flags = []
    if not text(entry, "license"):
        flags.append("missing license")
    if not text(entry, "integrity"):
        flags.append("missing integrity value")
    resolved = entry.get("resolved")
    if not isinstance(resolved, str) or not resolved.startswith(STANDARD_SOURCE):
        flags.append("non-standard source")
    if not text(entry, "version"):
        flags.append("missing version")
    return flags


def collect(cloud=ROOT / "cloud"):
    """Group the third-party entries of every local lock file."""
    locks = sorted(cloud.glob("*/package-lock.json"))
    if not locks:
        raise ValueError("no package-lock.json found under cloud/")
    groups = []
    for lock in locks:
        data = json.loads(lock.read_text(encoding="utf-8"))
        packages = data.get("packages")
        if not isinstance(packages, dict):
            raise ValueError("unsupported lock file: " + lock.parent.name)
        root = packages.get("")
        groups.append({
            "package": (Path(cloud.name) / lock.parent.relative_to(cloud)).as_posix(),
            "name": root.get("name", "") if isinstance(root, dict) and isinstance(root.get("name"), str) else "",
            "entries": [
                {
                    "path": path,
                    "name": (entry.get("name") if isinstance(entry.get("name"), str)
                             else path.split("node_modules/")[-1]).strip(),
                    "version": text(entry, "version"),
                    "license": text(entry, "license"),
                    "review": review(entry),
                }
                for path, entry in sorted(packages.items())
                if path and isinstance(entry, dict)
            ],
        })
    return groups


def cell(value):
    cleaned = value.replace("|", "\\|").strip()
    return cleaned if cleaned else "—"


def render(groups):
    lines = [
        "# Local third-party dependency inventory",
        "",
        "Source: local package-lock.json files only. node_modules is never read and no network access is performed. Resolved addresses, integrity values and tokens are never echoed.",
        "Review flags are informational only and draw no legal conclusion.",
        "",
    ]
    total = flagged = 0
    counts = {}
    for group in groups:
        lines.append("## " + group["package"] + (" — " + cell(group["name"]) if group["name"] else ""))
        lines.append("")
        if not group["entries"]:
            lines.append("No third-party entries.")
            lines.append("")
            continue
        lines.append("| lock path | name | version | license | needs review |")
        lines.append("| --- | --- | --- | --- | --- |")
        for entry in group["entries"]:
            total += 1
            review_text = "; ".join(entry["review"])
            if review_text:
                flagged += 1
                for flag in entry["review"]:
                    counts[flag] = counts.get(flag, 0) + 1
            lines.append("| " + " | ".join((cell(entry["path"]), cell(entry["name"]),
                                          cell(entry["version"]), cell(entry["license"]),
                                          cell(review_text))) + " |")
        lines.append("")
    lines.extend((
        "## Summary",
        "",
        f"- packages: {len(groups)}",
        f"- third-party entries: {total}",
        f"- entries needing manual review: {flagged}",
    ))
    for flag in FLAGS:
        if counts.get(flag):
            lines.append(f"- {flag}: {counts[flag]} entries")
    return lines


def main():
    print("\n".join(render(collect())))
    return 0


if __name__ == "__main__":
    sys.exit(main())
