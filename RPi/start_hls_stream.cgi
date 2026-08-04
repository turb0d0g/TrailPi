#!/bin/bash
# start_hls_stream.cgi
#
# Hardened live HLS startup for Apache CGI on Raspberry Pi.
#
# Features:
# - Always prints CGI headers first
# - Uses absolute paths for playlist + segments
# - Prevents concurrent startup with a lock dir
# - Kills prior camera/ffmpeg processes from previous run
# - Fully cleans stale playlist/segment artifacts
# - Starts exactly one camera writer + one ffmpeg muxer
# - Waits until playlist exists AND referenced segments exist AND HTTP serves them
# - Writes ffmpeg stderr to a rolling ring log for remote diagnostics
# - Emits JSON-safe diagnostics

echo "Content-Type: application/json"
echo "Cache-Control: no-store"
echo ""

umask 022
PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
exec 2>>/tmp/start_hls_stream.cgi.err
set -u
set -o pipefail

# ------------------------------------------------------------------------------
# Paths / constants
# ------------------------------------------------------------------------------

STREAM_DIR="/var/www/html/hls"
PLAYLIST="$STREAM_DIR/stream.m3u8"
SEGMENT_PATTERN="$STREAM_DIR/stream%06d.ts"
SNAPSHOT="$STREAM_DIR/snapshot.jpg"

LOG="/tmp/hls_stream.log"
INFO_JSON="/tmp/hls_stream.json"
PID_FILE="/tmp/hls_stream.pid"
FIFO="/tmp/hls_stream_fifo"
LOCK_DIR="/tmp/hls_stream.lock"

FFMPEG_RING_LOG="/tmp/hls_ffmpeg_ring.log"
FFMPEG_RING_WRITER="/usr/local/bin/ffmpeg_ring_writer.sh"

START_TIMEOUT_SECONDS=12
SEGMENT_TARGET_SECONDS=2
SEGMENT_LIST_SIZE=8
DELETE_THRESHOLD=2

# ------------------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------------------

ts() { date -Iseconds; }

ip_first() {
  hostname -I 2>/dev/null | awk '{print $1}'
}

log() {
  printf "[%s] %s\n" "$(ts)" "$*" >> "$LOG"
}

json_escape_py() {
  if command -v python3 >/dev/null 2>&1; then
    python3 - <<'PY'
import json,sys
print(json.dumps(sys.stdin.read()))
PY
  else
    sed 's/\\/\\\\/g; s/"/\\"/g; s/\r//g; :a;N;$!ba;s/\n/\\n/g' | awk '{printf "\"%s\"", $0}'
  fi
}

json_lines_py() {
  if command -v python3 >/dev/null 2>&1; then
    python3 - <<'PY'
import json,sys
print(json.dumps(sys.stdin.read().splitlines()))
PY
  else
    awk 'BEGIN{print "["} {gsub(/\\/,"\\\\"); gsub(/"/,"\\\""); printf "%s\"%s\"", (NR==1?"":","), $0} END{print "]"}'
  fi
}

emit_json_error() {
  local code="$1"
  local message="$2"
  local detail="${3:-}"
  local ip tail_json

  ip="$(ip_first)"
  tail_json="[]"
  if [ -f "$LOG" ]; then
    tail_json="$(tail -n 120 "$LOG" 2>/dev/null | json_lines_py)"
  fi

  cat <<JSON
{
  "status":"error",
  "error":"$code",
  "message":$(printf "%s" "$message" | json_escape_py),
  "detail":$(printf "%s" "$detail" | json_escape_py),
  "timestamp":"$(ts)",
  "ip":"$ip",
  "url":"http://$ip/hls/stream.m3u8",
  "snapshot":"http://$ip/hls/snapshot.jpg",
  "files":{
    "stream_dir":"$STREAM_DIR",
    "playlist":"$PLAYLIST",
    "log":"$LOG",
    "pid_file":"$PID_FILE",
    "info_json":"$INFO_JSON",
    "fifo":"$FIFO",
    "ffmpeg_ring_log":"$FFMPEG_RING_LOG"
  },
  "log_tail": $tail_json
}
JSON
}

pgid_of() {
  ps -o pgid= -p "$1" 2>/dev/null | tr -d ' '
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

json_num() {
  local key="$1"
  local file="$2"
  awk -v k="\"$key\"" -F: '$1 ~ k { gsub(/[^0-9]/,"",$2); print $2; exit }' "$file"
}

stop_previous_if_any() {
  [ -f "$INFO_JSON" ] || return 0

  local cam_pid cam_pgid ff_pid ff_pgid
  cam_pid="$(json_num camera_pid "$INFO_JSON")"
  cam_pgid="$(json_num camera_pgid "$INFO_JSON")"
  ff_pid="$(json_num ffmpeg_pid "$INFO_JSON")"
  ff_pgid="$(json_num ffmpeg_pgid "$INFO_JSON")"

  [ -n "$cam_pid" ] && log "stopping previous camera pid=$cam_pid pgid=$cam_pgid" && softkill_group "$cam_pid" "$cam_pgid"
  [ -n "$ff_pid" ] && log "stopping previous ffmpeg pid=$ff_pid pgid=$ff_pgid" && softkill_group "$ff_pid" "$ff_pgid"

  rm -f "$INFO_JSON" "$PID_FILE" 2>/dev/null || true
}

kill_strays() {
  local pids
  pids="$(pgrep -af 'rpicam-vid|libcamera-vid|ffmpeg.*stream\.m3u8' 2>/dev/null || true)"
  if [ -n "$pids" ]; then
    log "stray processes detected:"
    printf "%s\n" "$pids" >> "$LOG"
  fi

  pkill -TERM -f 'ffmpeg.*stream\.m3u8' 2>/dev/null || true
  pkill -TERM -f 'rpicam-vid' 2>/dev/null || true
  pkill -TERM -f 'libcamera-vid' 2>/dev/null || true
  sleep 1
  pkill -KILL -f 'ffmpeg.*stream\.m3u8' 2>/dev/null || true
  pkill -KILL -f 'rpicam-vid' 2>/dev/null || true
  pkill -KILL -f 'libcamera-vid' 2>/dev/null || true
}

read_playlist_segments() {
  [ -s "$PLAYLIST" ] || return 1
  awk '
    /^[^#].*\.ts([?].*)?$/ { print $0 }
  ' "$PLAYLIST" | tail -n 3
}

segment_exists_on_disk() {
  local seg="$1"
  [ -n "$seg" ] || return 1
  [ -s "$STREAM_DIR/$seg" ]
}

segment_http_200() {
  local seg="$1"
  [ -n "$seg" ] || return 1
  command -v curl >/dev/null 2>&1 || return 0

  local code
  code="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1/hls/$seg" 2>/dev/null || echo 000)"
  [ "$code" = "200" ]
}

playlist_http_200() {
  command -v curl >/dev/null 2>&1 || return 0
  local code
  code="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1/hls/stream.m3u8" 2>/dev/null || echo 000)"
  [ "$code" = "200" ]
}

spawn() {
  local name="$1"
  shift
  local pid pg

  if command -v setsid >/dev/null 2>&1; then
    setsid "$@" >>"$LOG" 2>&1 &
    pid=$!
    pg=$pid
  else
    "$@" >>"$LOG" 2>&1 &
    pid=$!
    pg="$(pgid_of "$pid")"
  fi

  log "spawned $name pid=$pid pgid=$pg cmd=$*"
  echo "$pid $pg"
}

# ------------------------------------------------------------------------------
# Fresh log
# ------------------------------------------------------------------------------

: > "$LOG"
log "========== start_hls_stream.cgi begin =========="

# ------------------------------------------------------------------------------
# Acquire lock
# ------------------------------------------------------------------------------

if ! mkdir "$LOCK_DIR" 2>/dev/null; then
  emit_json_error "startup_locked" "another HLS startup is already in progress" "lock_dir=$LOCK_DIR"
  exit 0
fi

cleanup_lock() {
  rmdir "$LOCK_DIR" 2>/dev/null || true
}
trap cleanup_lock EXIT

# ------------------------------------------------------------------------------
# Detect binaries
# ------------------------------------------------------------------------------

VID_BIN="$(command -v rpicam-vid || command -v libcamera-vid || true)"
STILL_BIN="$(command -v rpicam-still || command -v libcamera-still || true)"
FFMPEG="$(command -v ffmpeg || true)"

if [ -z "$VID_BIN" ]; then
  emit_json_error "missing_video_binary" "need rpicam-vid or libcamera-vid" "PATH=$PATH"
  exit 0
fi

if [ -z "$FFMPEG" ]; then
  emit_json_error "missing_ffmpeg" "ffmpeg not found" "PATH=$PATH"
  exit 0
fi

if [ ! -x "$FFMPEG_RING_WRITER" ]; then
  emit_json_error "missing_ring_writer" "ffmpeg ring writer not found or not executable" "$FFMPEG_RING_WRITER"
  exit 0
fi

VID_FLAVOR="rpicam"
case "$VID_BIN" in
  *libcamera-vid) VID_FLAVOR="libcamera" ;;
esac

log "VID_BIN=$VID_BIN"
log "STILL_BIN=${STILL_BIN:-<none>}"
log "FFMPEG=$FFMPEG"
log "VID_FLAVOR=$VID_FLAVOR"
log "FFMPEG_RING_WRITER=$FFMPEG_RING_WRITER"
log "FFMPEG_RING_LOG=$FFMPEG_RING_LOG"

# ------------------------------------------------------------------------------
# Stop previous run + strays
# ------------------------------------------------------------------------------

stop_previous_if_any
kill_strays

# ------------------------------------------------------------------------------
# Filesystem prep
# ------------------------------------------------------------------------------

mkdir -p "$STREAM_DIR" >>"$LOG" 2>&1 || {
  emit_json_error "mkdir_failed" "failed to create stream dir" "$STREAM_DIR"
  exit 0
}

chown www-data:www-data "$STREAM_DIR" >>"$LOG" 2>&1 || true
chmod 2775 "$STREAM_DIR" >>"$LOG" 2>&1 || chmod 755 "$STREAM_DIR" >>"$LOG" 2>&1 || true

rm -f "$PLAYLIST" "$SNAPSHOT" "$FIFO" "$STREAM_DIR"/stream*.ts >>"$LOG" 2>&1 || true

if ! mkfifo -m 660 "$FIFO" >>"$LOG" 2>&1; then
  emit_json_error "mkfifo_failed" "failed to create fifo" "$FIFO"
  exit 0
fi
log "FIFO created at $FIFO"

: > "$FFMPEG_RING_LOG"
chmod 664 "$FFMPEG_RING_LOG" 2>/dev/null || true
log "ffmpeg ring log reset at $FFMPEG_RING_LOG"

# ------------------------------------------------------------------------------
# Snapshot best-effort
# ------------------------------------------------------------------------------

if [ -n "${STILL_BIN:-}" ]; then
  if [ "$VID_FLAVOR" = "rpicam" ]; then
    "$STILL_BIN" -n -t 1 --width 1280 --height 720 -o "$SNAPSHOT" >>"$LOG" 2>&1 || log "snapshot failed"
  else
    "$STILL_BIN" --immediate --nopreview --timeout 1 --width 1280 --height 720 -o "$SNAPSHOT" >>"$LOG" 2>&1 || log "snapshot failed"
  fi
else
  log "no still binary found; skipping snapshot"
fi

# ------------------------------------------------------------------------------
# Start camera -> FIFO
# ------------------------------------------------------------------------------

if [ "$VID_FLAVOR" = "rpicam" ]; then
  out="$(
    spawn "camera" \
      "$VID_BIN" \
      -n \
      -t 0 \
      --codec h264 \
      --inline \
      --framerate 30 \
      --width 1280 \
      --height 720 \
      --intra 60 \
      --flush \
      -o "$FIFO"
  )"
else
  out="$(
    spawn "camera" \
      "$VID_BIN" \
      -t 0 \
      --inline \
      --framerate 30 \
      --width 1280 \
      --height 720 \
      --intra 60 \
      -o "$FIFO"
  )"
fi

CAM_PID="${out%% *}"
CAM_PGID="${out##* }"

sleep 0.35

# ------------------------------------------------------------------------------
# Start ffmpeg -> HLS
# ------------------------------------------------------------------------------

out="$(
  if command -v setsid >/dev/null 2>&1; then
    setsid "$FFMPEG" \
      -hide_banner \
      -loglevel info \
      -fflags +genpts+nobuffer \
      -flags low_delay \
      -analyzeduration 0 \
      -probesize 32k \
      -f h264 \
      -i "$FIFO" \
      -map 0:v:0 \
      -c:v copy \
      -fps_mode passthrough \
      -f hls \
      -hls_time "$SEGMENT_TARGET_SECONDS" \
      -hls_list_size "$SEGMENT_LIST_SIZE" \
      -hls_delete_threshold "$DELETE_THRESHOLD" \
      -hls_allow_cache 0 \
      -hls_segment_type mpegts \
      -hls_flags delete_segments+independent_segments+omit_endlist+program_date_time+temp_file \
      -hls_segment_filename "$SEGMENT_PATTERN" \
      -start_number 0 \
      "$PLAYLIST" \
      >>"$LOG" 2> >("$FFMPEG_RING_WRITER" "$FFMPEG_RING_LOG" 1500) &
    pid=$!
    pg=$pid
  else
    "$FFMPEG" \
      -hide_banner \
      -loglevel info \
      -fflags +genpts+nobuffer \
      -flags low_delay \
      -analyzeduration 0 \
      -probesize 32k \
      -f h264 \
      -i "$FIFO" \
      -map 0:v:0 \
      -c:v copy \
      -fps_mode passthrough \
      -f hls \
      -hls_time "$SEGMENT_TARGET_SECONDS" \
      -hls_list_size "$SEGMENT_LIST_SIZE" \
      -hls_delete_threshold "$DELETE_THRESHOLD" \
      -hls_allow_cache 0 \
      -hls_segment_type mpegts \
      -hls_flags delete_segments+independent_segments+omit_endlist+program_date_time+temp_file \
      -hls_segment_filename "$SEGMENT_PATTERN" \
      -start_number 0 \
      "$PLAYLIST" \
      >>"$LOG" 2> >("$FFMPEG_RING_WRITER" "$FFMPEG_RING_LOG" 1500) &
    pid=$!
    pg="$(pgid_of "$pid")"
  fi

  log "spawned ffmpeg pid=$pid pgid=$pg with ring_log=$FFMPEG_RING_LOG"
  echo "$pid $pg"
)"

FF_PID="${out%% *}"
FF_PGID="${out##* }"

log "camera pid=$CAM_PID pgid=$CAM_PGID"
log "ffmpeg pid=$FF_PID pgid=$FF_PGID"

cat > "$PID_FILE" <<EOF
# started: $(ts)
camera $CAM_PID $CAM_PGID
ffmpeg $FF_PID $FF_PGID
EOF

# ------------------------------------------------------------------------------
# Readiness gate
# ------------------------------------------------------------------------------

HOST_IP="$(ip_first)"
STARTED_AT="$(ts)"

playlist_ok=false
playlist_http_ok=false
segments_ok=false
segments_http_ok=false

deadline=$(( $(date +%s) + START_TIMEOUT_SECONDS ))

while [ "$(date +%s)" -lt "$deadline" ]; do
  cam_alive=false
  ff_alive=false

  kill -0 "$CAM_PID" 2>/dev/null && cam_alive=true
  kill -0 "$FF_PID" 2>/dev/null && ff_alive=true

  if [ -s "$PLAYLIST" ]; then
    playlist_ok=true
  else
    playlist_ok=false
  fi

  if playlist_http_200; then
    playlist_http_ok=true
  else
    playlist_http_ok=false
  fi

  segments_ok=false
  segments_http_ok=false

  if [ "$playlist_ok" = true ]; then
    segs="$(read_playlist_segments || true)"
    if [ -n "$segs" ]; then
      disk_count=0
      http_count=0
      while IFS= read -r seg; do
        [ -n "$seg" ] || continue
        if segment_exists_on_disk "$seg"; then
          disk_count=$((disk_count + 1))
        fi
        if segment_http_200 "$seg"; then
          http_count=$((http_count + 1))
        fi
      done <<EOF
$segs
EOF

      [ "$disk_count" -ge 2 ] && segments_ok=true
      [ "$http_count" -ge 2 ] && segments_http_ok=true
    fi
  fi

  log "gate cam_alive=$cam_alive ff_alive=$ff_alive playlist_ok=$playlist_ok playlist_http_ok=$playlist_http_ok segments_ok=$segments_ok segments_http_ok=$segments_http_ok"

  if [ "$ff_alive" = true ] &&
     [ "$playlist_ok" = true ] &&
     [ "$playlist_http_ok" = true ] &&
     [ "$segments_ok" = true ] &&
     [ "$segments_http_ok" = true ]; then
    break
  fi

  if [ "$ff_alive" = false ]; then
    break
  fi

  sleep 0.35
done

# ------------------------------------------------------------------------------
# Failure path
# ------------------------------------------------------------------------------

if ! kill -0 "$FF_PID" 2>/dev/null; then
  log "ffmpeg died during startup"
  softkill_group "$CAM_PID" "$CAM_PGID" || true
  softkill_group "$FF_PID" "$FF_PGID" || true
  rm -f "$FIFO" "$PID_FILE" "$INFO_JSON" "$PLAYLIST" "$STREAM_DIR"/stream*.ts 2>/dev/null || true

  emit_json_error \
    "pipeline_died" \
    "camera or ffmpeg exited during startup" \
    "cam_alive=$(kill -0 "$CAM_PID" 2>/dev/null && echo true || echo false) ff_alive=false playlist_exists=$([ -s "$PLAYLIST" ] && echo true || echo false)"
  exit 0
fi

if [ "$playlist_ok" != true ] || [ "$segments_ok" != true ] || [ "$segments_http_ok" != true ]; then
  log "startup timed out before stream became fetchable"
  softkill_group "$CAM_PID" "$CAM_PGID" || true
  softkill_group "$FF_PID" "$FF_PGID" || true
  rm -f "$FIFO" "$PID_FILE" "$INFO_JSON" "$PLAYLIST" "$STREAM_DIR"/stream*.ts 2>/dev/null || true

  emit_json_error \
    "startup_timeout" \
    "playlist or segments never became fetchable" \
    "playlist_ok=$playlist_ok playlist_http_ok=$playlist_http_ok segments_ok=$segments_ok segments_http_ok=$segments_http_ok"
  exit 0
fi

# ------------------------------------------------------------------------------
# Persist metadata
# ------------------------------------------------------------------------------

tmpfile="$(mktemp /tmp/hls_stream.XXXXXX.json)"
cat > "$tmpfile" <<JSON
{
  "status":"running",
  "started_at":"$STARTED_AT",
  "ip":"$HOST_IP",
  "flavor":"$VID_FLAVOR",
  "paths":{
    "stream_dir":"$STREAM_DIR",
    "playlist":"$PLAYLIST",
    "segment_pattern":"$SEGMENT_PATTERN",
    "snapshot":"$SNAPSHOT",
    "log":"$LOG",
    "fifo":"$FIFO",
    "pid_file":"$PID_FILE",
    "ffmpeg_ring_log":"$FFMPEG_RING_LOG"
  },
  "flat":{
    "camera_pid":$CAM_PID,
    "camera_pgid":$CAM_PGID,
    "ffmpeg_pid":$FF_PID,
    "ffmpeg_pgid":$FF_PGID
  }
}
JSON
mv -f "$tmpfile" "$INFO_JSON"

log "startup successful"

# ------------------------------------------------------------------------------
# Success response
# ------------------------------------------------------------------------------

cat <<JSON
{
  "status":"running",
  "timestamp":"$(ts)",
  "ip":"$HOST_IP",
  "url":"http://$HOST_IP/hls/stream.m3u8",
  "snapshot":"http://$HOST_IP/hls/snapshot.jpg",
  "flavor":"$VID_FLAVOR",
  "files":{
    "stream_dir":"$STREAM_DIR",
    "playlist":"$PLAYLIST",
    "segment_pattern":"$SEGMENT_PATTERN",
    "fifo":"$FIFO",
    "log":"$LOG",
    "pid_file":"$PID_FILE",
    "info_json":"$INFO_JSON",
    "ffmpeg_ring_log":"$FFMPEG_RING_LOG"
  },
  "processes":{
    "camera":{"pid":"$CAM_PID","pgid":"$CAM_PGID"},
    "ffmpeg":{"pid":"$FF_PID","pgid":"$FF_PGID"}
  },
  "gate":{
    "playlist_ok":$playlist_ok,
    "playlist_http_ok":$playlist_http_ok,
    "segments_ok":$segments_ok,
    "segments_http_ok":$segments_http_ok
  }
}
JSON
