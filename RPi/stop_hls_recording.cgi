#!/bin/bash
# stop_hls_record.cgi — stop the current recording and return file + URL
set -euo pipefail
umask 022

# ===== CONFIG =====
PID_FILE="/tmp/hls_record.pid"
META_FILE="/tmp/hls_record.meta"
LOCK_FILE="/tmp/hls_record.lock"
FFMPEG_LOG="/tmp/hls_record_ffmpeg.log"

# ===== CGI helpers =====
hdr_json(){ printf 'Content-Type: application/json\r\nCache-Control: no-store\r\n'; }
hdr_len(){ printf 'Content-Length: %d\r\n\r\n' "${#1}"; }
ok(){ local j="$1"; hdr_json; hdr_len "$j"; printf '%s' "$j"; exit 0; }
fail(){ local c="$1" m="$2"; local j; j="$(printf '{"ok":false,"error":%q}\n' "$m")"; hdr_json; printf 'Status: %s\r\n' "$c"; hdr_len "$j"; printf '%s' "$j"; exit 0; }

# ===== Read meta (if any) =====
outfile=""; url=""
if [[ -f "$META_FILE" ]]; then
  # shellcheck disable=SC1090
  . "$META_FILE" || true
  outfile="${OUTFILE:-}"; url="${URL:-}"
fi

# ===== If no PID, still try to return file/url if known =====
if [[ ! -f "$PID_FILE" ]]; then
  if [[ -n "$outfile" && -f "$outfile" && -n "$url" ]]; then
    name="$(basename "$outfile")"
    ok "$(printf '{"ok":true,"file":%q,"url":%q}' "$name" "$url")"
  fi
  fail "409 Conflict" "no active recording"
fi

pid="$(cat "$PID_FILE" 2>/dev/null || echo "")"
if [[ -z "$pid" ]]; then
  rm -f "$PID_FILE"
  if [[ -n "$outfile" && -f "$outfile" && -n "$url" ]]; then
    name="$(basename "$outfile")"
    ok "$(printf '{"ok":true,"file":%q,"url":%q}' "$name" "$url")"
  fi
  fail "409 Conflict" "no active recording"
fi

# ===== Terminate ffmpeg process group =====
# TERM → brief wait → KILL (if needed)
kill -TERM "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
python3 - <<'PY'
import time; time.sleep(2.5/1.0)  # ~2.5s grace
PY
if kill -0 "$pid" 2>/dev/null; then
  kill -KILL "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
  python3 - <<'PY'
import time; time.sleep(1.2/1.0)
PY
fi
rm -f "$PID_FILE"

# ===== Report file + url (if we have them) =====
if [[ -n "$outfile" && -f "$outfile" && -n "$url" ]]; then
  name="$(basename "$outfile")"
  # leave $META_FILE for a moment so late callers can still retrieve; then clear
  rm -f "$META_FILE"
  ok "$(printf '{"ok":true,"file":%q,"url":%q}' "$name" "$url")"
fi

# If we get here, we don't know the final path; fail clearly
fail "500 Internal Server Error" "recording stopped but output unknown (no META)"
