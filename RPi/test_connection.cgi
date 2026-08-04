#!/usr/bin/env python3
"""Authenticated HairPi connectivity probe.

Authentication:
    X-Pi-Secret: <secret>

Secret file:
    /etc/hairpi/pi-secret
"""

from __future__ import annotations

import datetime as dt
import hmac
import json
import os
import socket
import sys
from pathlib import Path
from typing import Any

SECRET_FILE = Path("/etc/hairpi/pi-secret")
MAX_HEADER_LENGTH = 4096


def write_json(status: str, status_code: int, payload: dict[str, Any]) -> None:
    body = json.dumps(payload, separators=(",", ":"), ensure_ascii=False)
    sys.stdout.write(f"Status: {status_code} {status}\r\n")
    sys.stdout.write("Content-Type: application/json; charset=utf-8\r\n")
    sys.stdout.write("Cache-Control: no-store, max-age=0\r\n")
    sys.stdout.write("Pragma: no-cache\r\n")
    sys.stdout.write("X-Content-Type-Options: nosniff\r\n")
    sys.stdout.write(f"Content-Length: {len(body.encode('utf-8'))}\r\n")
    sys.stdout.write("\r\n")
    sys.stdout.write(body)


def load_expected_secret() -> str:
    try:
        value = SECRET_FILE.read_text(encoding="utf-8").rstrip("\r\n")
    except FileNotFoundError as exc:
        raise RuntimeError(f"Secret file is missing: {SECRET_FILE}") from exc
    except OSError as exc:
        raise RuntimeError(f"Secret file is unreadable: {SECRET_FILE}: {exc}") from exc

    if not value:
        raise RuntimeError(f"Secret file is empty: {SECRET_FILE}")
    return value


def main() -> int:
    try:
        expected = load_expected_secret()
    except RuntimeError as exc:
        write_json(
            "Internal Server Error",
            500,
            {
                "ok": False,
                "status": "failure",
                "message": str(exc),
            },
        )
        return 1

    supplied = os.environ.get("HTTP_X_PI_SECRET", "")

    if not supplied or len(supplied) > MAX_HEADER_LENGTH:
        write_json(
            "Forbidden",
            403,
            {
                "ok": False,
                "status": "failure",
                "message": "Invalid credentials",
            },
        )
        return 0

    if not hmac.compare_digest(supplied.encode("utf-8"), expected.encode("utf-8")):
        write_json(
            "Forbidden",
            403,
            {
                "ok": False,
                "status": "failure",
                "message": "Invalid credentials",
            },
        )
        return 0

    now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
    write_json(
        "OK",
        200,
        {
            "ok": True,
            "status": "success",
            "message": "Authenticated connection successful",
            "host": socket.gethostname(),
            "timestamp": now.isoformat().replace("+00:00", "Z"),
        },
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
