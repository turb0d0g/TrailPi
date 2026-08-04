# API Reference

> **TrailPi REST API**
>
> Version: 1.x
>
> Authentication: Required
>
> Transport: HTTPS
>
> Response Format: JSON

---

# Overview

The TrailPi API provides secure access to hardware, telemetry, diagnostics, and system management capabilities running on a Raspberry Pi.

The API was intentionally designed around simple, resource-oriented endpoints that are easy to understand, debug, and extend.

Every endpoint follows several guiding principles:

- HTTPS only
- JSON request/response
- Stateless communication
- Explicit error reporting
- Consistent response structure
- Authentication before execution

The API intentionally separates presentation from hardware access.

The iOS application never communicates directly with GPIO or Linux services. All hardware interaction occurs through authenticated server-side endpoints.

---

# Base URL

Remote deployment

```
https://remote.trailpi.org/cgi-bin/
```

Example

```
https://remote.trailpi.org/cgi-bin/monitoring_v12.py
```

---

# Authentication

Every protected endpoint requires the TrailPi shared secret.

Header:

```
X-Pi-Secret: <secret>
```

Example

```http
GET /cgi-bin/relay.cgi HTTP/1.1

Host: remote.trailpi.org

X-Pi-Secret: ***************
```

Unauthorized requests return

```http
403 Forbidden
```

---

# Response Format

Successful requests

```json
{
    "success": true,
    "timestamp": "2026-08-03T20:15:22Z",
    "data": {
    }
}
```

---

Failed requests

```json
{
    "success": false,
    "error": {
        "code": "AUTH_FAILED",
        "message": "Authentication failed."
    }
}
```

---

# Error Codes

| Code | Description |
|--------|-------------|
| AUTH_FAILED | Authentication failed |
| INVALID_REQUEST | Invalid request |
| INVALID_PARAMETER | Unsupported parameter |
| CAMERA_BUSY | Camera already active |
| CAMERA_OFFLINE | Camera unavailable |
| STREAM_NOT_READY | Stream unavailable |
| HARDWARE_ERROR | Hardware failure |
| SERVICE_UNAVAILABLE | Backend unavailable |
| INTERNAL_ERROR | Unexpected server error |

---

# Metrics

Endpoint

```
GET /monitoring_v12.py
```

Description

Returns current system telemetry.

Example

```http
GET /cgi-bin/monitoring_v12.py
```

Example Response

```json
{
  "cpu_percent": 11.2,
  "memory_percent": 28.4,
  "cpu_temperature_c": 46.3,
  "disk_percent": 37.1,
  "uptime_seconds": 215623,
  "hostname": "trailpi",
  "heartbeat": "online"
}
```

---

# Heartbeat

Endpoint

```
GET /heartbeat.cgi
```

Purpose

Returns heartbeat status.

Example Response

```json
{
    "status":"online",
    "last_seen":"2026-08-03T20:14:02Z",
    "uptime_seconds":215623
}
```

---

# Camera

## Start Stream

```
POST /start_hls_stream.cgi
```

Response

```json
{
    "success":true
}
```

---

## Stop Stream

```
POST /stop_hls_stream.cgi
```

---

## Snapshot

```
POST /snapshot.cgi
```

Returns

JPEG image.

---

## Start Recording

```
POST /start_hls_record.cgi
```

---

## Stop Recording

```
POST /stop_hls_record.cgi
```

---

# Camera Diagnostics

```
GET /camera_diagnostics.cgi
```

Purpose

Returns operational information about the complete streaming pipeline.

Example

```json
{
  "camera_process":true,
  "ffmpeg_process":true,
  "playlist_exists":true,
  "segments":8,
  "latest_segment_age":1.1,
  "startup_time_ms":1223
}
```

---

# Relay

## Status

```
GET /relay.cgi
```

Response

```json
{
    "relay":true
}
```

---

## Turn On

```
POST /relay.cgi?action=on
```

---

## Turn Off

```
POST /relay.cgi?action=off
```

---

## Pulse

```
POST /relay.cgi?action=pulse
```

---

# PWM Fan

```
GET /fan.cgi
```

Returns

```json
{
  "rpm":1452,
  "duty":72,
  "mode":"automatic",
  "temperature":39.8
}
```

---

Set Manual Speed

```
POST /fan.cgi
```

Body

```json
{
    "mode":"manual",
    "duty":65
}
```

---

Automatic Mode

```json
{
    "mode":"automatic"
}
```

---

# Temperature

```
GET /temperature.cgi
```

Example

```json
{
    "ambient_c":26.8,
    "cpu_c":45.2
}
```

---

# Bright Pi

Status

```
GET /brightpi.cgi
```

---

IR On

```
POST /brightpi.cgi?action=ir_on
```

---

IR Off

```
POST /brightpi.cgi?action=ir_off
```

---

White LEDs

```
POST /brightpi.cgi?action=white_on
```

---

Brightness

```
POST /brightpi.cgi
```

```json
{
    "brightness":70
}
```

---

# Diagnostics

```
GET /diagnostics.cgi
```

Returns

- Service health
- Runtime state
- Active processes
- Errors
- Warnings
- Recommendations

Example

```json
{
  "overall":"healthy",
  "camera":"healthy",
  "fan":"healthy",
  "relay":"healthy",
  "heartbeat":"healthy"
}
```

---

# Historical Metrics

```
GET /history.cgi
```

Parameters

```
15m

1h

6h

12h

24h
```

Example

```
GET /history.cgi?range=24h
```

---

# Health Check

```
GET /health.cgi
```

Example

```json
{
    "status":"healthy"
}
```

---

# API Design Principles

Every endpoint follows several architectural rules.

## One Responsibility

Each endpoint performs one operation.

---

## Predictable JSON

Responses follow a consistent schema.

---

## Explicit Errors

Failures always explain what happened.

---

## Stateless

Each request contains all information required for execution.

---

## Observable

Every endpoint supports diagnostics and logging.

---

# Versioning

Future API revisions will maintain backwards compatibility whenever practical.

Breaking changes will be introduced through versioned endpoints.

Example

```
/v2/camera
```

rather than changing existing behavior.

---

# Example Swift Request

```swift
var request = URLRequest(url: url)

request.addValue(secret, forHTTPHeaderField: "X-Pi-Secret")

let (data, _) = try await URLSession.shared.data(for: request)

let metrics = try JSONDecoder().decode(Metrics.self, from: data)
```

---

# Example cURL

```bash
curl \
-H "X-Pi-Secret: YOUR_SECRET" \
https://remote.trailpi.org/cgi-bin/monitoring_v12.py
```

---

# API Philosophy

The TrailPi API was intentionally designed to remain simple, predictable, and easy to debug.

Rather than exposing hardware directly, every capability is presented through secure, well-defined interfaces that separate the mobile application from embedded hardware.

This approach allows both the iOS application and Raspberry Pi software to evolve independently while preserving compatibility, maintainability, and long-term reliability.
