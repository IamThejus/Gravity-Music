#!/usr/bin/env python3
"""Checks docs/status.json, the service message shown in the app.

Run before pushing:  python tool/check_status.py
CI runs it too (.github/workflows/check-status.yml). The format is described
in the README under "Service messages".
"""

import json
import re
import sys
from datetime import date, datetime
from pathlib import Path

DEFAULT = Path(__file__).resolve().parent.parent / "docs" / "status.json"
TYPES = ("issue", "maintenance", "fixed", "info")
TEXT = {"id": 60, "title": 60, "message": 240}
KEYS = {*TEXT, "type", "notify", "until", "updated", "minVersion", "maxVersion"}


def _is_date(value):
    return (isinstance(value, str) and re.fullmatch(r"\d{4}-\d\d-\d\d", value)
            and _parses(date.fromisoformat, value))


def _is_time(value):
    # A time zone is required: "20:00" alone means a different moment to
    # every reader.
    return (isinstance(value, str)
            and re.search(r"T\d\d:\d\d.*(Z|[+-]\d\d:\d\d)$", value)
            and _parses(datetime.fromisoformat, value.replace("Z", "+00:00")))


def _parses(fn, value):
    try:
        fn(value)
        return True
    except ValueError:
        return False


def problems(text):
    """Everything wrong with the file's [text], as readable sentences."""
    try:
        data = json.loads(text)
    except json.JSONDecodeError as e:
        return [f"Not valid JSON: {e.msg} on line {e.lineno}. "
                "Look for a missing comma or quote there or just above."]
    if not isinstance(data, dict):
        return ["The file must hold one { } object."]
    if not data:
        return []  # no message

    out = [f'Unknown field "{k}" (typo?).' for k in data if k not in KEYS]
    for key, limit in TEXT.items():
        value = data.get(key)
        if not isinstance(value, str) or not value.strip():
            out.append(f'"{key}" is required.')
        elif len(value) > limit:
            out.append(f'"{key}" is {len(value)} characters; keep it to {limit}.')
    if data.get("type") not in TYPES:
        out.append(f'"type" must be one of: {", ".join(TYPES)}.')
    if not isinstance(data.get("notify", False), bool):
        out.append('"notify" must be true or false, without quotes.')
    if "until" in data and not _is_date(data["until"]):
        out.append('"until" must be a date like 2026-12-31.')
    if "updated" in data and not _is_time(data["updated"]):
        out.append('"updated" must be a time like 2026-12-17T21:30:00+05:30.')
    for key in ("minVersion", "maxVersion"):
        if key in data and not re.fullmatch(r"\d+\.\d+\.\d+", str(data[key])):
            out.append(f'"{key}" must be a version like 3.0.1.')
    return out


def main():
    path = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT
    found = problems(path.read_text(encoding="utf-8"))
    for p in found:
        print(f"{path.name}: {p}")
    if found:
        return 1
    data = json.loads(path.read_text(encoding="utf-8"))
    if not data:
        print("OK: no message is shown.")
    else:
        where = "card on Home" + (" and a notification" if data.get("notify") else "")
        print(f'OK: "{data["title"]}" ({where}).')
    return 0


if __name__ == "__main__":
    sys.exit(main())
