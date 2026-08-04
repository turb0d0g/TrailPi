# Troubleshooting Guide

> *The goal is not simply to fix problems. The goal is to understand why they occurred.*

---

# Overview

TrailPi was designed around observability.

Nearly every subsystem exposes diagnostics intended to help identify failures before manual intervention becomes necessary.

This guide provides a systematic process for diagnosing the most common operational issues.

---

# Troubleshooting Philosophy

When diagnosing problems, always work from the highest layer downward.

```text
SwiftUI Application
        │
        ▼
HTTPS Connectivity
        │
        ▼
Cloudflare Tunnel
        │
        ▼
Apache
        │
        ▼
CGI
        │
        ▼
Linux Services
        │
        ▼
Hardware
```

Never assume the hardware is the problem.

Verify each layer independently.

---

# Quick Health Checklist

Before investigating a specific issue verify:

✅ Raspberry Pi powered

✅ Network connectivity

✅ Apache running

✅ Cloudflare Tunnel connected

✅ Camera detected

✅ Authentication working

✅ System services running

✅ Diagnostics reporting healthy

---

# Camera Will Not Stream

## Symptoms

- Black video
- Infinite loading
- Playlist missing
- Stream unavailable

---

## Verify Camera

```bash
rpicam-hello
```

Expected

```
Camera detected
```

---

## Verify Camera Process

```bash
ps aux | grep rpicam
```

---

## Verify FFmpeg

```bash
ps aux | grep ffmpeg
```

---

## Verify Playlist

```bash
ls -l /var/www/html/hls
```

Expected

```
index.m3u8

segment000.ts

segment001.ts
```

---

## Verify Apache

```bash
systemctl status apache2
```

---

## View Logs

```bash
journalctl -u trailpi-camera
```

---

## Common Causes

Camera already in use

Missing playlist

FFmpeg crashed

Permission issue

Incomplete startup

---

## Resolution

Restart

```bash
sudo systemctl restart trailpi-camera
```

If necessary

```bash
sudo pkill rpicam

sudo pkill ffmpeg
```

Then restart.

---

# Camera Diagnostics Fail

Verify

```bash
curl \
-H "X-Pi-Secret: SECRET" \
https://hostname/cgi-bin/camera_diagnostics.cgi
```

Expected

```json
{
    "healthy":true
}
```

---

# Relay Doesn't Switch

Verify

```bash
gpioinfo
```

Confirm GPIO ownership.

---

Verify CGI

```bash
curl relay.cgi
```

---

Verify relay wiring.

---

Restart

```bash
systemctl restart trailpi-relay
```

---

# Fan RPM Incorrect

Verify

```bash
cat fan.json
```

---

Measure

PWM

RPM

Temperature

---

Check

Power

Ground

PWM wire

Tachometer

---

Restart

```bash
systemctl restart trailpi-fan
```

---

# Temperature Incorrect

Verify sensor

```bash
ls /sys/bus/w1/devices
```

Expected

```
28-xxxxxxxxxxxx
```

---

Read sensor

```bash
cat temperature
```

---

Verify pull-up resistor.

---

Verify wiring.

---

# Heartbeat Offline

Check service

```bash
systemctl status trailpi-heartbeat
```

---

View logs

```bash
journalctl -u trailpi-heartbeat
```

---

Verify outbound connectivity

```bash
ping google.com
```

---

Verify endpoint

```bash
curl heartbeat_url
```

---

# Cloudflare Offline

Status

```bash
systemctl status cloudflared
```

Logs

```bash
journalctl -u cloudflared
```

Restart

```bash
sudo systemctl restart cloudflared
```

---

# Apache Errors

Status

```bash
systemctl status apache2
```

Logs

```bash
tail -100 /var/log/apache2/error.log
```

---

Restart

```bash
systemctl restart apache2
```

---

# Authentication Failed

Verify

```
X-Pi-Secret
```

matches server configuration.

Verify

```
/etc/trailpi/pi-secret
```

---

Permissions

```bash
chmod 600
```

---

# LTE Issues

Verify modem

```bash
mmcli -L
```

---

Signal

```bash
mmcli -m 0
```

---

Interface

```bash
ip addr
```

---

Reconnect

```bash
nmcli connection up cellular
```

---

# High CPU

Check

```bash
top
```

or

```bash
htop
```

---

Determine

Camera?

FFmpeg?

Python?

Apache?

---

# Storage Full

Check

```bash
df -h
```

---

Largest directories

```bash
du -sh *
```

---

Remove

Old recordings

Old logs

Old HLS segments

---

# Memory Issues

```bash
free -h
```

Look for

OOM

Swapping

Memory leaks

---

# Diagnostics Healthy But UI Wrong

Verify

JSON

Example

```bash
curl monitoring_v12.py
```

Ensure

Expected fields

Correct values

Valid JSON

---

# Unexpected Behavior

Follow this order

```
Observe

↓

Reproduce

↓

Collect Diagnostics

↓

Collect Logs

↓

Verify Hardware

↓

Confirm Configuration

↓

Identify Root Cause

↓

Implement Fix

↓

Validate Fix

↓

Document Lesson Learned
```

Never skip steps.

---

# Engineering Checklist

Before changing code ask

Did the hardware fail?

Did networking fail?

Did authentication fail?

Did configuration change?

Did logs change?

Can I reproduce it?

Can diagnostics explain it?

---

# Recovery Checklist

If unsure

Restart only ONE service.

Verify.

Observe.

Continue.

Avoid restarting the entire system until individual components have been verified.

---

# Escalation Path

```
UI

↓

API

↓

Apache

↓

CGI

↓

Python

↓

Systemd

↓

Linux

↓

Hardware
```

Every issue can be isolated by progressively moving deeper into the stack.

---

# Lessons Learned

Most failures originate from one of four areas.

- Configuration
- Resource ownership
- Timing
- Assumptions

TrailPi emphasizes diagnostics because systems that explain their failures are significantly easier to maintain.

---

# Final Thoughts

Troubleshooting should be systematic rather than reactive.

By validating one layer at a time, collecting diagnostics before making changes, and focusing on root causes rather than symptoms, most issues can be identified quickly without introducing additional complexity.

The goal is not simply to restore functionality.

The goal is to understand why the failure occurred so that the system becomes more reliable after every incident.
