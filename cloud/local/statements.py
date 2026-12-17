"""Split reviewed local migrations using SQLite statement boundaries."""
import json
import sqlite3
from pathlib import Path

def statements(source):
    pending = ""
    for line in source.splitlines(keepends=True):
        if line.lstrip().startswith("--"):
            continue
        for char in line:
            pending += char
            if char == ";" and sqlite3.complete_statement(pending):
                yield pending.strip()
                pending = ""
    if pending.strip():
        raise ValueError("incomplete migration")

if __name__ == "__main__":
    paths=sorted((Path(__file__).resolve().parents[1]/"migrations").glob("[0-9][0-9][0-9][0-9]_*.sql"))
    print(json.dumps([s for p in paths for s in statements(p.read_text())]))
