#!/usr/bin/env python3

from __future__ import annotations

import ipaddress
import json
import os
import platform
import socket
import subprocess
import traceback
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

SCHEMA_VERSION = 1


def log(message: str) -> None:
    print(f"[rpi_info.cgi] {message}", file=os.sys.stderr, flush=True)


def run(command: list[str], timeout: float = 5.0) -> str:
    log(f"exec: {' '.join(command)}")
    completed = subprocess.run(
        command,
        check=False,
        capture_output=True,
        text=True,
        timeout=timeout,
        env={**os.environ, "LC_ALL": "C", "LANG": "C"},
    )

    if completed.returncode != 0:
        stderr = completed.stderr.strip()
        log(f"command failed rc={completed.returncode} stderr={stderr}")
        return ""

    return completed.stdout.strip()


def field(label: str, value: Any) -> dict[str, str]:
    text = "" if value is None else str(value).strip()
    return {"label": label, "value": text}


def read_text(path: str) -> str:
    try:
        return Path(path).read_text(encoding="utf-8", errors="replace").replace("\x00", "").strip()
    except OSError as exc:
        log(f"read failed path={path} error={exc}")
        return ""


def parse_key_value_file(path: str, separator: str = "=") -> dict[str, str]:
    output: dict[str, str] = {}
    for raw_line in read_text(path).splitlines():
        if separator not in raw_line:
            continue
        key, value = raw_line.split(separator, 1)
        output[key.strip()] = value.strip().strip('"')
    return output


def format_uptime(seconds: float) -> str:
    total_minutes = max(0, int(seconds // 60))
    days, remaining_minutes = divmod(total_minutes, 24 * 60)
    hours, minutes = divmod(remaining_minutes, 60)
    return f"{days} days, {hours} hours, {minutes} minutes"


def general_info() -> list[dict[str, str]]:
    cpuinfo = parse_key_value_file("/proc/cpuinfo", separator=":")
    os_release = parse_key_value_file("/etc/os-release")

    uptime_raw = read_text("/proc/uptime").split()
    uptime_seconds = float(uptime_raw[0]) if uptime_raw else 0.0

    users_output = run(["who"])
    user_sessions = len([line for line in users_output.splitlines() if line.strip()])

    fqdns = run(["hostname", "--all-fqdns"])
    if not fqdns:
        fallback_fqdn = socket.getfqdn()
        fqdns = fallback_fqdn if fallback_fqdn != socket.gethostname() else ""

    architecture = platform.machine()
    bits = platform.architecture()[0].replace("bit", "")

    return [
        field("Device", read_text("/proc/device-tree/model") or platform.platform()),
        field("Revision", cpuinfo.get("Revision", "")),
        field("Serial", cpuinfo.get("Serial", "")),
        field("OS release", os_release.get("PRETTY_NAME", platform.platform())),
        field("OS architecture", architecture),
        field("Bits", bits),
        field("Uptime", format_uptime(uptime_seconds)),
        field("Users", user_sessions),
        field("Hostname", socket.gethostname()),
        field("FQDNs", fqdns),
    ]


def cpu_temperature_c() -> float | None:
    candidates = [
        "/sys/class/thermal/thermal_zone0/temp",
        "/sys/devices/virtual/thermal/thermal_zone0/temp",
    ]

    for path in candidates:
        raw = read_text(path)
        if not raw:
            continue
        try:
            value = float(raw)
            return value / 1000.0 if value > 1000 else value
        except ValueError:
            log(f"invalid thermal value path={path} value={raw}")

    return None


def cpu_info() -> dict[str, Any]:
    details: list[dict[str, str]] = []
    vulnerabilities: list[dict[str, str]] = []

    raw = run(["lscpu", "--json"], timeout=8.0)
    if raw:
        try:
            payload = json.loads(raw)
            for item in payload.get("lscpu", []):
                label = str(item.get("field", "")).strip().rstrip(":")
                value = str(item.get("data", "")).strip()
                if not label:
                    continue

                destination = vulnerabilities if label.lower().startswith("vulnerability ") else details
                destination.append(field(label, value))
        except (TypeError, ValueError, json.JSONDecodeError) as exc:
            log(f"lscpu JSON parse failed error={exc}")

    if not details:
        load_1, load_5, load_15 = os.getloadavg()
        details.extend(
            [
                field("Load average (last minute)", f"{load_1:.2f}"),
                field("Load average (last 5 minutes)", f"{load_5:.2f}"),
                field("Load average (last 15 minutes)", f"{load_15:.2f}"),
                field("Architecture", platform.machine()),
                field("CPU(s)", os.cpu_count() or ""),
            ]
        )
    else:
        load_1, load_5, load_15 = os.getloadavg()
        load_fields = [
            field("Load average (last minute)", f"{load_1:.2f}"),
            field("Load average (last 5 minutes)", f"{load_5:.2f}"),
            field("Load average (last 15 minutes)", f"{load_15:.2f}"),
        ]
        details = load_fields + details

    normalized_vulnerabilities: list[dict[str, str]] = []
    for item in vulnerabilities:
        label = item["label"]
        if label.lower().startswith("vulnerability "):
            label = "Vulnerability " + label[len("Vulnerability "):].replace("_", " ").capitalize()
        normalized_vulnerabilities.append(field(label, item["value"]))

    return {
        "details": details,
        "vulnerabilities": normalized_vulnerabilities,
        "temperatureC": cpu_temperature_c(),
    }


def ram_info() -> list[dict[str, str]]:
    raw = run(["free", "-m"])
    for line in raw.splitlines():
        columns = line.split()
        if columns and columns[0] == "Mem:" and len(columns) >= 7:
            return [
                field("Total", f"{columns[1]} MB"),
                field("Used", f"{columns[2]} MB"),
                field("Free", f"{columns[3]} MB"),
                field("Available", f"{columns[6]} MB"),
            ]

    meminfo = parse_key_value_file("/proc/meminfo", separator=":")

    def kib_to_mb(value: str) -> str:
        try:
            kib = int(value.split()[0])
            return f"{kib // 1024} MB"
        except (ValueError, IndexError):
            return value

    return [
        field("Total", kib_to_mb(meminfo.get("MemTotal", ""))),
        field("Free", kib_to_mb(meminfo.get("MemFree", ""))),
        field("Available", kib_to_mb(meminfo.get("MemAvailable", ""))),
    ]


def file_system_info() -> list[dict[str, Any]]:
    raw = run(
        ["df", "-BM", "--output=fstype,size,used,avail,pcent,target", "/"],
        timeout=8.0,
    )
    lines = [line.strip() for line in raw.splitlines() if line.strip()]
    if len(lines) < 2:
        return []

    columns = lines[-1].split()
    if len(columns) < 6:
        return []

    fs_type, total, used, available, used_percent = columns[:5]
    mountpoint = " ".join(columns[5:])

    def spaced_mb(value: str) -> str:
        return value[:-1] + " MB" if value.endswith("M") else value

    return [
        {
            "name": mountpoint,
            "fields": [
                field("File System", fs_type),
                field("Total", spaced_mb(total)),
                field("Used", spaced_mb(used)),
                field("Available", spaced_mb(available)),
                field("Used", used_percent),
                field("Mountpoint", mountpoint),
            ],
        }
    ]


def prefix_to_netmask(prefix: int) -> str:
    return str(ipaddress.IPv4Network(f"0.0.0.0/{prefix}").netmask)


def network_info() -> list[dict[str, Any]]:
    raw = run(["ip", "-j", "address", "show"], timeout=8.0)
    if not raw:
        return []

    try:
        interfaces = json.loads(raw)
    except json.JSONDecodeError as exc:
        log(f"ip JSON parse failed error={exc}")
        return []

    output: list[dict[str, Any]] = []

    for interface in interfaces:
        name = str(interface.get("ifname", "")).strip()
        if not name:
            continue

        fields: list[dict[str, str]] = []
        addresses = interface.get("addr_info", [])

        ipv4_addresses = [item for item in addresses if item.get("family") == "inet"]
        ipv6_addresses = [item for item in addresses if item.get("family") == "inet6"]

        for address in ipv4_addresses:
            local = address.get("local", "")
            prefix = int(address.get("prefixlen", 0))
            fields.append(field("IP Address", f"{local}/{prefix}"))
            fields.append(field("Netmask", prefix_to_netmask(prefix)))
            if address.get("broadcast"):
                fields.append(field("Broadcast", address["broadcast"]))

        for address in ipv6_addresses:
            local = address.get("local", "")
            prefix = int(address.get("prefixlen", 0))
            fields.append(field("IPv6 Address", f"{local}/{prefix}"))

        mac = interface.get("address", "")
        if mac:
            fields.append(field("MAC Address", mac))

        output.append({"name": name, "fields": fields})

    return output


def build_payload() -> dict[str, Any]:
    return {
        "success": True,
        "schemaVersion": SCHEMA_VERSION,
        "generatedAt": datetime.now(timezone.utc).isoformat(),
        "error": None,
        "general": general_info(),
        "cpu": cpu_info(),
        "ram": ram_info(),
        "fileSystems": file_system_info(),
        "network": network_info(),
    }


def emit(payload: dict[str, Any], status: str = "200 OK") -> None:
    encoded = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
    print(f"Status: {status}")
    print("Content-Type: application/json; charset=utf-8")
    print("Cache-Control: no-store, max-age=0")
    print("X-Content-Type-Options: nosniff")
    print()
    print(encoded)


def main() -> None:
    try:
        emit(build_payload())
    except Exception as exc:  # CGI must always emit valid JSON.
        log(f"fatal error={exc}\n{traceback.format_exc()}")
        emit(
            {
                "success": False,
                "schemaVersion": SCHEMA_VERSION,
                "generatedAt": datetime.now(timezone.utc).isoformat(),
                "error": str(exc),
                "general": [],
                "cpu": {"details": [], "vulnerabilities": [], "temperatureC": None},
                "ram": [],
                "fileSystems": [],
                "network": [],
            },
            status="500 Internal Server Error",
        )


if __name__ == "__main__":
    main()
