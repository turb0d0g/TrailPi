#!/bin/bash
# start_hls_record.cgi — start recording the current HLS stream into a single MP4
set -euo pipefail
umask 022

# ===== CONFIG =====
STREAM_DIR="/var/www/html/hls"
RECORD_DIR="${STREAM_DIR}/recordings"
PUBLIC_BASE="/hls/recordings"               # URL path prefix
PID_FILE="/tmp/hls_record.pid"
META_FILE="/tmp/hls_record.meta"
LOCK_FILE="/tmp/hls_record.lock"
FFMPEG_LOG="/tmp/hls_record_ffmpeg.log"

# Where to read from; override with ?source=
DEFAULT_SOURCE_URL="http://127.0.0.1/hls/stream.m3u8"

# Binaries
FFMPEG="/usr/bin/ffmpeg"
FLOCK="/usr/bin/flock"

# ===== CGI helpers =====
hdr_json(){ printf 'Content-Type: application/json\r\nCache-Control: no-store\r\n'; }
hdr_len(){ printf 'Content-Length: %d\r\n\r\n' "${#1}"; }
ok(){ local j="$1"; hdr_json; hdr_len "$j"; printf '%s' "$j"; exit 0; }
fail(){ local c="$1" m="$2"; local j; j="$(printf '{"ok":false,"error":%q}\n' "$m")"; hdr_json; printf 'Status: %s\r\n' "$c"; hdr_len "$j"; printf '%s' "$j"; exit 0; }

urldecode(){ python3 - <<'PY' "$1"
import sys,urllib.parse; print(urllib.parse.unquote(sys.argv[1]))
PY
}

# ===== Parse query =====
declare -A Q=()
if [[ "${QUERY_STRING:-}" != "" ]]; then
  IFS='&' read -r -a kv <<<"$QUERY_STRING"
  for pair in "${kv[@]}"; do
    k="${pair%%=*}"; v="${pair#*=}"
    k="$(urldecode "$k")"; v="$(urldecode "$v")"
    Q["$k"]="$v"
  done
fi
LABEL="${Q[label]:-capture}"
SRC_URL="${Q[source]:-$DEFAULT_SOURCE_URL}"
# width/height/fps accepted for compatibility; stream-copy ignores them
WIDTH="${Q[width]:-1280}"
HEIGHT="${Q[height]:-720}"
FPS="${Q[fps]:-30}"

# ===== Validate env =====
[[ -x "$FFMPEG" ]] || fail "500 Internal Server Error" "ffmpeg not found at $FFMPEG"
mkdir -p "$RECORD_DIR" || true
[[ -w "$RECORD_DIR" ]] || fail "500 Internal Server Error" "RECORD_DIR not writable: $RECORD_DIR"

# ===== Concurrency guard =====
exec 9>"$LOCK_FILE"
if ! $FLOCK -n 9; then
  fail "409 Conflict" "recording already starting (lock busy)"
fi
if [[ -f "$PID_FILE" ]] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
  fail "409 Conflict" "recording already running (pid=$(cat "$PID_FILE"))"
fi

# ===== Filename =====
ts="$(date +%Y%m%d_%H%M%S)"
base="${LABEL}_${ts}"                # <— this is the 'base' you decode in iOS
outfile="${RECORD_DIR}/${base}.mp4"
i=1
while [[ -e "$outfile" ]]; do
  outfile="${RECORD_DIR}/${base}_$((i)).mp4"; ((i++))
done
name="$(basename "$outfile")"
url="${PUBLIC_BASE}/${name}"

# ===== Launch ffmpeg (stream copy into MP4) =====
# Faststart + fragmented moov gives a playable file even if interrupted.
setsid bash -c \
  "exec \"$FFMPEG\" -hide_banner -nostdin -loglevel error \
     -reconnect 1 -reconnect_streamed 1 -reconnect_delay_max 2 \
     -i \"$SRC_URL\" -c copy -movflags +faststart+frag_keyframe+empty_moov -f mp4 \"$outfile\" \
     >>\"$FFMPEG_LOG\" 2>&1" </dev/null &

pid=$!
echo "$pid" > "$PID_FILE"
{
  echo "OUTFILE=$outfile"
  echo "URL=$url"
  echo "BASE=$base"
  echo "START_TS=$(date +%s)"
  echo "LABEL=$LABEL"
  echo "SRC=$SRC_URL"
} > "$META_FILE"

# Quick sanity: if it dies immediately, fail
sleep 0.35
if ! kill -0 "$pid" 2>/dev/null; then
  rm -f "$PID_FILE" "$META_FILE"
  fail "500 Internal Server Error" "ffmpeg failed to start; see $FFMPEG_LOG"
fi

ok "$(printf '{"ok":true,"base":%q,"message":"recording"}' "$base")"
