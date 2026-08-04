# Deployment Guide

> *Deploying software reliably is as important as writing it.*

---

# Overview

TrailPi is designed to operate as a remotely managed monitoring platform running on Raspberry Pi hardware.

The deployment architecture separates responsibilities between:

- Raspberry Pi hardware
- Linux operating system
- Apache web services
- Background system services
- SwiftUI mobile application
- Cloud infrastructure

The deployment process focuses on repeatability, maintainability, and operational reliability.

---

# Deployment Architecture

```text
                Internet
                    │
                    ▼
          Cloudflare Tunnel
                    │
                    ▼
          Apache Web Server
                    │
          ┌─────────┴─────────┐
          ▼                   ▼
     CGI Endpoints      Static Content
          │
          ▼
     Python / Bash Services
          │
          ▼
      Linux Services
          │
          ▼
    Raspberry Pi Hardware
```

---

# Hardware Requirements

Minimum recommended hardware

- Raspberry Pi 4
- Raspberry Pi Camera Module 3
- MicroSD Card (32GB+)
- LTE Modem (optional)
- DS18B20 Temperature Sensor
- PWM Fan
- Relay Module
- Bright Pi (optional)

---

# Software Requirements

Operating System

```
Raspberry Pi OS
(Debian Linux)
```

Packages

```
apache2

python3

ffmpeg

git

curl

cloudflared

systemd

libcamera

rpicam-apps
```

---

# Directory Layout

```
/opt/trailpi/

/usr/lib/cgi-bin/

/etc/systemd/system/

/var/www/html/

/var/log/trailpi/

/etc/trailpi/
```

---

# Clone Repository

```bash
git clone https://github.com/turb0d0g/trailpi.git
```

---

# Install Dependencies

```bash
sudo apt update

sudo apt install apache2 python3 ffmpeg git curl
```

Install camera packages

```bash
sudo apt install rpicam-apps
```

---

# Install Apache

Enable CGI

```bash
sudo a2enmod cgid
```

Restart

```bash
sudo systemctl restart apache2
```

---

# Install CGI

Copy

```
cgi-bin/

↓

/usr/lib/cgi-bin/
```

Permissions

```bash
chmod +x *.cgi
```

---

# Install Services

Copy

```
systemd/

↓

/etc/systemd/system/
```

Reload

```bash
sudo systemctl daemon-reload
```

Enable

```bash
sudo systemctl enable trailpi-camera

sudo systemctl enable trailpi-heartbeat

sudo systemctl enable trailpi-fan

sudo systemctl enable trailpi-monitor
```

Start

```bash
sudo systemctl start trailpi-camera

sudo systemctl start trailpi-heartbeat

sudo systemctl start trailpi-monitor
```

---

# Configure Authentication

Create

```
/etc/trailpi/pi-secret
```

Example

```
<random-generated-secret>
```

Permissions

```bash
chmod 600 /etc/trailpi/pi-secret
```

---

# Configure Cloudflare

Login

```bash
cloudflared login
```

Create tunnel

```bash
cloudflared tunnel create trailpi
```

Configure

```bash
cloudflared tunnel route dns
```

Install service

```bash
sudo cloudflared service install
```

---

# Camera Verification

Verify camera

```bash
rpicam-hello
```

Capture

```bash
rpicam-still
```

Stream test

```bash
rpicam-vid
```

---

# Verify Apache

```bash
systemctl status apache2
```

Open

```
https://hostname/
```

---

# Verify Services

```bash
systemctl status trailpi-camera

systemctl status trailpi-heartbeat

systemctl status trailpi-monitor
```

---

# Verify API

Metrics

```bash
curl \
-H "X-Pi-Secret: SECRET" \
https://hostname/cgi-bin/monitoring_v12.py
```

Expected

```json
{
  "success": true
}
```

---

# Verify Streaming

Start stream

```
Camera View

↓

Start Stream

↓

Playlist Created

↓

Segments Generated

↓

Video Visible
```

---

# Verify Hardware

Relay

Temperature

Fan

Heartbeat

Camera

LTE

Diagnostics

Each subsystem should report healthy status.

---

# Logs

Apache

```
/var/log/apache2/
```

TrailPi

```
/var/log/trailpi/
```

System

```bash
journalctl
```

Camera

```bash
journalctl -u trailpi-camera
```

Heartbeat

```bash
journalctl -u trailpi-heartbeat
```

---

# Updating

Stop services

```bash
sudo systemctl stop trailpi-camera
```

Pull latest

```bash
git pull
```

Restart

```bash
sudo systemctl restart trailpi-camera
```

Verify

Diagnostics

Logs

Health

Streaming

---

# Backup Strategy

Recommended backups

```
Configuration

Secrets

Apache

Systemd

Scripts

CGI

Logs

Database (future)

Documentation
```

---

# Recovery

If deployment fails

Verify

✓ Apache

✓ CGI

✓ Camera

✓ Permissions

✓ Services

✓ Authentication

✓ Cloudflare

✓ Logs

Always diagnose before modifying.

---

# Deployment Principles

TrailPi deployments follow several engineering principles.

## Repeatable

Every deployment should produce the same result.

---

## Observable

Deployments should expose meaningful logs.

---

## Recoverable

Every deployment should have a rollback strategy.

---

## Secure

Authentication must be verified before deployment completes.

---

## Documented

Deployment steps should never depend upon tribal knowledge.

---

# Production Checklist

Before deployment

- Repository updated
- Dependencies installed
- Services enabled
- Authentication configured
- HTTPS verified
- Camera verified
- Diagnostics verified
- Logs verified
- Hardware verified
- Backup completed

---

# Deployment Philosophy

Deployment is not the final step of software development.

It is the beginning of operating software in the real world.

TrailPi's deployment process was intentionally designed to prioritize repeatability, reliability, observability, and maintainability so that every deployed system can be monitored, diagnosed, updated, and recovered with confidence.
