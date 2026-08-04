#!/usr/bin/env bash
set -euo pipefail
umask 022

HLS_DIR="/var/www/html/hls"
OUT="$HLS_DIR/snapshot_hls.jpg"

# If your HLS is on a different port, change to e.g. :8080
STREAM_URL="http://127.0.0.1/hls/stream.m3u8"

# --- produce an image (no stdout writes yet!) ---
mkdir -p "$HLS_DIR"

if command -v ffmpeg >/dev/null 2>&1; then
  # grab one frame from the live HLS; quiet logs to avoid corrupting headers
  ffmpeg -loglevel error -y -i "$STREAM_URL" -frames:v 1 -q:v 2 "$OUT"
  chmod 0644 "$OUT"
else
  # optional: fallback (will fail if camera is busy)
  if command -v libcamera-jpeg >/dev/null 2>&1; then
    libcamera-jpeg -n -o "$OUT" --width 1280 --height 720 --quality 90
    chmod 0644 "$OUT"
  fi
fi

# --- HTTP headers (CGI) ---
printf 'Status: 200 OK\r\n'
printf 'Content-Type: application/json\r\n'
printf 'Cache-Control: no-store\r\n'
printf '\r\n'

# --- body ---
PI_IP="$(hostname -I | awk '{print $1}')"
printf '{"ok":true,"url":"http://%s/hls/snapshot_hls.jpg"}\n' "$PI_IP"
