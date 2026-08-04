#!/bin/bash
# stop_hls_stream.cgi
#
# Stops the HLS pipeline using metadata from /tmp/hls_stream.json
# and performs hard cleanup of playlist, segments, snapshot, fifo, pid metadata,
# and ffmpeg ring-log state.

echo "Content-Type: application/json"
echo "Cache-Control: no-store"
echo ""

umask 022
PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
exec 2>>/tmp/stop_hls_stream.cgi.err
set -u
set -o pipefail

INFO_JSON="/tmp/hls_stream.json"
PID_FILE="/tmp/hls_stream.pid"
LOCK_DIR="/tmp/hls_stream.lock"

ts() { date -Iseconds; }

pgid_of() {
  ps -o pgid= -p "$1" 2>/dev/null | tr -d ' '
}

json_num() {
  local key="$1"
  local file="$2"
  awk -v k="\"$key\"" -F: '$1 ~ k { gsub(/[^0-9]/,"",$2); print $2; exit }' "$file"
}

json_path_str() {
  local want="$1"
  local file="$2"
  awk -F\" -v k="$want" '
    /"paths"[[:space:]]*:/ { inpaths=1 }
    inpaths && $2==k { print $4; exit }
    inpaths && /\}/ { exit }
  ' "$file"
}

softkill_group() {
  local pid="${1:-}"
  local pg="${2:-}"

  [ -n "$pid" ] || return 0
  kill -0 "$pid" 2>/dev/null || return 0

  if [ -z "$pg" ]; then
    pg="$(pgid_of "$pid")"
  fi

  if [ -n "$pg" ]; then
    kill -TERM -- "-$pg" 2>/dev/null || true
  else
    kill -TERM "$pid" 2>/dev/null || true
  fi

  for _ in 1 2 3 4; do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 1
  done

  if [ -n "$pg" ]; then
    kill -KILL -- "-$pg" 2>/dev/null || true
  else
    kill -KILL "$pid" 2>/dev/null || true
  fi
}

warnings=()
removed=()

CAM_PID=""
CAM_PGID=""
FFMPEG_PID=""
FFMPEG_PGID=""
STREAM_DIR=""
PLAYLIST=""
FIFO=""
SNAPSHOT=""
SEGMENT_PATTERN=""
FFMPEG_RING_LOG=""
LOGFILE=""

if [ -f "$INFO_JSON" ]; then
  CAM_PID="$(json_num camera_pid "$INFO_JSON")"
  CAM_PGID="$(json_num camera_pgid "$INFO_JSON")"
  FFMPEG_PID="$(json_num ffmpeg_pid "$INFO_JSON")"
  FFMPEG_PGID="$(json_num ffmpeg_pgid "$INFO_JSON")"

  STREAM_DIR="$(json_path_str stream_dir "$INFO_JSON")"
  PLAYLIST="$(json_path_str playlist "$INFO_JSON")"
  FIFO="$(json_path_str fifo "$INFO_JSON")"
  SNAPSHOT="$(json_path_str snapshot "$INFO_JSON")"
  SEGMENT_PATTERN="$(json_path_str segment_pattern "$INFO_JSON")"
  FFMPEG_RING_LOG="$(json_path_str ffmpeg_ring_log "$INFO_JSON")"
  LOGFILE="$(json_path_str log "$INFO_JSON")"
else
  warnings+=("info_json_missing")
fi

cam_alive_before=false
cam_alive_after=false
ff_alive_before=false
ff_alive_after=false

if [ -n "$CAM_PID" ] && kill -0 "$CAM_PID" 2>/dev/null; then
  cam_alive_before=true
  softkill_group "$CAM_PID" "$CAM_PGID"
  kill -0 "$CAM_PID" 2>/dev/null && cam_alive_after=true
fi

if [ -n "$FFMPEG_PID" ] && kill -0 "$FFMPEG_PID" 2>/dev/null; then
  ff_alive_before=true
  softkill_group "$FFMPEG_PID" "$FFMPEG_PGID"
  kill -0 "$FFMPEG_PID" 2>/dev/null && ff_alive_after=true
fi

# Extra insurance against strays
pkill -TERM -f 'ffmpeg.*stream\.m3u8' 2>/dev/null || true
pkill -TERM -f 'rpicam-vid' 2>/dev/null || true
pkill -TERM -f 'libcamera-vid' 2>/dev/null || true
sleep 1
pkill -KILL -f 'ffmpeg.*stream\.m3u8' 2>/dev/null || true
pkill -KILL -f 'rpicam-vid' 2>/dev/null || true
pkill -KILL -f 'libcamera-vid' 2>/dev/null || true

# Cleanup artifacts
if [ -n "$FIFO" ] && [ -e "$FIFO" ]; then
  rm -f "$FIFO" 2>/dev/null && removed+=("$FIFO")
fi

if [ -n "$PLAYLIST" ] && [ -e "$PLAYLIST" ]; then
  rm -f "$PLAYLIST" 2>/dev/null && removed+=("$PLAYLIST")
fi

if [ -n "$SNAPSHOT" ] && [ -e "$SNAPSHOT" ]; then
  rm -f "$SNAPSHOT" 2>/dev/null && removed+=("$SNAPSHOT")
fi

if [ -n "$STREAM_DIR" ] && [ -d "$STREAM_DIR" ]; then
  while IFS= read -r f; do
    rm -f "$f" 2>/dev/null && removed+=("$f")
  done < <(find "$STREAM_DIR" -maxdepth 1 -type f -name 'stream*.ts' 2>/dev/null | sort)
fi

if [ -n "$FFMPEG_RING_LOG" ] && [ -e "$FFMPEG_RING_LOG" ]; then
  rm -f "$FFMPEG_RING_LOG" 2>/dev/null && removed+=("$FFMPEG_RING_LOG")
fi

if [ -e "$PID_FILE" ]; then
  rm -f "$PID_FILE" 2>/dev/null && removed+=("$PID_FILE")
fi

if [ -e "$INFO_JSON" ]; then
  rm -f "$INFO_JSON" 2>/dev/null && removed+=("$INFO_JSON")
fi

if [ -e "$LOCK_DIR" ]; then
  rmdir "$LOCK_DIR" 2>/dev/null && removed+=("$LOCK_DIR")
fi

printf '{\n'
printf '  "status":"stopped",\n'
printf '  "timestamp":"%s",\n' "$(ts)"
printf '  "processes":{\n'
printf '    "camera":{"pid":"%s","pgid":"%s","alive_before":%s,"alive_after":%s},\n' \
  "${CAM_PID:-}" "${CAM_PGID:-}" "$cam_alive_before" "$cam_alive_after"
printf '    "ffmpeg":{"pid":"%s","pgid":"%s","alive_before":%s,"alive_after":%s}\n' \
  "${FFMPEG_PID:-}" "${FFMPEG_PGID:-}" "$ff_alive_before" "$ff_alive_after"
printf '  },\n'
printf '  "paths":{\n'
printf '    "stream_dir":"%s",\n' "${STREAM_DIR:-}"
printf '    "playlist":"%s",\n' "${PLAYLIST:-}"
printf '    "fifo":"%s",\n' "${FIFO:-}"
printf '    "snapshot":"%s",\n' "${SNAPSHOT:-}"
printf '    "segment_pattern":"%s",\n' "${SEGMENT_PATTERN:-}"
printf '    "ffmpeg_ring_log":"%s",\n' "${FFMPEG_RING_LOG:-}"
printf '    "log":"%s",\n' "${LOGFILE:-}"
printf '    "pid_file":"%s",\n' "$PID_FILE"
printf '    "info_json":"%s"\n' "$INFO_JSON"
printf '  },\n'
printf '  "removed":['
for i in "${!removed[@]}"; do
  [ $i -gt 0 ] && printf ','
  printf '"%s"' "${removed[$i]}"
done
printf '],\n'
printf '  "warnings":['
for i in "${!warnings[@]}"; do
  [ $i -gt 0 ] && printf ','
  printf '"%s"' "${warnings[$i]}"
done
printf ']\n'
printf '}\n'
