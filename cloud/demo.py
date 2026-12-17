"""Render a synthetic UTC audit summary, without reading user data."""
import json
import time
from contextlib import closing
from datetime import datetime, timezone

from cloud.audit import list_events, purge_expired
from cloud.storage import migrate, open_local


def events(now_ms):
    labels = {"login": "管理员登录", "register": "设备注册", "policy_change": "配置变更"}
    with closing(open_local()) as db:
        migrate(db)
        for i, (age, action, reason) in enumerate([
            (31 * 86400, "login", "ok"), (480, "login", "ok"),
            (420, "register", "ok"), (300, "policy_change", "conflict"),
            (240, "policy_change", "ok"),
        ]):
            changed = action == "policy_change" and reason == "ok"
            db.execute("""INSERT INTO audit_events
                (occurred_at_ms, correlation_id, actor_id, device_id, action,
                 result, reason_code, version_before, version_after)
                 VALUES (?,?,?,?,?,?,?,?,?)""",
                (now_ms-age*1000, f"{i:032x}", "a"*32, None if action=="login" else "1"*32,
                 action, "success" if reason=="ok" else "failure", reason,
                 1 if changed else None, 2 if changed else None))
        purge_expired(db, now_ms=now_ms)
        return [dict(Action=labels[r["action"]],
                     Time=datetime.fromtimestamp(r["occurred_at_ms"]/1000, timezone.utc).strftime("%m-%d %H:%M"),
                     Actor="演示管理员", Device="demo-01" if r["device_id"] else "—",
                     Result="成功" if r["result"]=="success" else "版本冲突")
                for r in list_events(db)]


if __name__ == "__main__":
    print(json.dumps(events(time.time_ns()//1_000_000), ensure_ascii=False))
