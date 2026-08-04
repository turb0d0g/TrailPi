# TrailPi Architecture

> *A modular, production-style remote monitoring platform designed around reliability, observability, and long-term maintainability.*

---

# Architectural Philosophy

TrailPi was intentionally designed as a collection of independent systems that communicate through well-defined interfaces.

Rather than tightly coupling the mobile application directly to hardware, every layer has a specific responsibility.

This approach provides several important benefits:

- Easier debugging
- Better fault isolation
- Independent development
- Simpler maintenance
- Safer feature expansion
- Cleaner testing

Each subsystem can evolve independently without requiring significant changes elsewhere in the platform.

---

# High-Level System Architecture

```mermaid
flowchart LR

A[iPhone / iPad<br/>SwiftUI App]

B[Cloudflare Tunnel]

C[Apache Web Server]

D[CGI Services]

E[Python/Bash Services]

F[Linux System]

G[Hardware Layer]

H[Camera Module 3]

I[Temperature Sensors]

J[Relay]

K[PWM Fan]

L[Bright Pi]

M[Heartbeat Service]

N[Metrics Service]

A -->|HTTPS| B

B --> C

C --> D

D --> E

E --> F

F --> G

G --> H
G --> I
G --> J
G --> K
G --> L

M --> D

N --> D
```

---

# Layered Architecture

TrailPi consists of six logical layers.

```text
──────────────────────────────────────────────

SwiftUI User Interface

──────────────────────────────────────────────

Networking Layer

──────────────────────────────────────────────

Apache CGI API

──────────────────────────────────────────────

Business Logic

──────────────────────────────────────────────

Linux Services

──────────────────────────────────────────────

Hardware

──────────────────────────────────────────────
```

Each layer has clearly defined responsibilities.

---

# SwiftUI Application

The iOS application serves as the presentation layer.

Responsibilities include:

- Device management
- Live camera viewing
- Relay control
- Temperature monitoring
- Historical charts
- Camera diagnostics
- Fan management
- Hardware status
- Authentication
- User interaction

The application intentionally contains **no GPIO logic**.

All hardware interaction occurs on the Raspberry Pi.

---

# Cloud Infrastructure

TrailPi supports secure remote connectivity without exposing inbound ports.

Cloudflare Tunnel provides:

- HTTPS encryption
- Public endpoint
- Automatic TLS
- No router configuration
- Simplified deployment

This allows remote management from virtually anywhere while minimizing network exposure.

---

# Apache CGI Layer

Apache serves as the API gateway.

Responsibilities:

- Authentication
- Request validation
- CGI execution
- JSON responses
- Error handling

Typical endpoints include:

```text
/cgi-bin/monitoring_v12.py

/cgi-bin/start_hls_stream.cgi

/cgi-bin/start_hls_record.cgi

/cgi-bin/stop_hls_record.cgi

/cgi-bin/snapshot.cgi

/cgi-bin/camera_diagnostics.cgi

/cgi-bin/fan.cgi

/cgi-bin/relay.cgi

/cgi-bin/wittypi_temperature.cgi

/cgi-bin/heartbeat.cgi
```

Each endpoint has one responsibility.

---

# Business Logic Layer

Business logic lives primarily in Python and Bash.

Examples include:

Camera management

Fan control

Telemetry collection

Diagnostics

Health monitoring

Authentication

Heartbeat

Historical metrics

Resource cleanup

The CGI layer simply delegates work to these services.

---

# Linux Service Layer

Long-running functionality is managed using systemd.

Examples:

```text
camera.service

heartbeat.service

fan-control.service

telemetry.service

cleanup.service

cloudflared.service

apache2.service
```

Each service can:

- Restart independently
- Log independently
- Fail independently
- Recover independently

This improves overall system reliability.

---

# Hardware Layer

TrailPi currently integrates:

## Raspberry Pi 4

Primary compute platform.

---

## Camera Module 3 NoIR

Provides:

- Live HLS streaming
- Recording
- Snapshots

---

## DS18B20

Ambient enclosure monitoring.

---

## PWM Fan

Automatic thermal management.

---

## Relay

Remote power switching.

---

## Bright Pi

Infrared illumination.

---

## RGB Heartbeat

Visual system health indicator.

---

# Authentication Flow

```mermaid
sequenceDiagram

participant App

participant Apache

participant CGI

participant Pi

App->>Apache: HTTPS Request

Apache->>CGI: Execute Endpoint

CGI->>CGI: Validate Secret

alt Valid

CGI->>Pi: Execute Command

Pi-->>CGI: Result

CGI-->>App: JSON

else Invalid

CGI-->>App: HTTP 403

end
```

Authentication is performed before hardware interaction occurs.

---

# Camera Pipeline

```mermaid
flowchart LR

Camera

-->

rpicam-vid

-->

FFmpeg

-->

HLS Playlist

-->

Apache

-->

SwiftUI Player
```

The pipeline was designed for reliability.

Diagnostics continuously monitor:

- Camera process
- FFmpeg
- Playlist
- Segments
- Startup timing
- Logs

---

# Metrics Pipeline

```mermaid
flowchart LR

Linux

-->

Telemetry Collector

-->

JSON

-->

Apache CGI

-->

SwiftUI Dashboard
```

Metrics include:

CPU

Memory

Disk

Temperature

Voltage

LTE

Heartbeat

Fan RPM

Power source

Historical data

---

# Diagnostics Architecture

Observability was considered a first-class engineering feature.

Every subsystem reports health information.

Examples:

Camera diagnostics

Relay diagnostics

Fan diagnostics

Temperature diagnostics

Heartbeat diagnostics

Streaming diagnostics

Authentication diagnostics

LTE diagnostics

This allows failures to be diagnosed remotely without SSH access.

---

# Failure Recovery

TrailPi was designed to recover automatically whenever possible.

Examples include:

Restart failed services

Clean stale lock files

Terminate orphaned processes

Remove abandoned FIFOs

Rebuild HLS playlists

Verify camera ownership

Validate startup state

Recover streaming

This significantly reduces manual intervention.

---

# Security Model

Security principles include:

- HTTPS only
- Secret-based authentication
- Server-side validation
- No exposed GPIO
- No direct shell access
- Least privilege
- Input validation

Future improvements may include:

OAuth

JWT

Mutual TLS

Hardware-backed secrets

---

# Design Principles

Every architectural decision follows these principles.

## Separation of Concerns

Each subsystem owns one responsibility.

---

## Modular Design

Components communicate through stable interfaces.

---

## Reliability

Failures should be isolated.

---

## Observability

Systems should explain their failures.

---

## Maintainability

Architecture should become easier—not harder—to extend.

---

## Incremental Development

Small validated improvements outperform large rewrites.

---

# Why This Architecture?

TrailPi intentionally favors long-term maintainability over short-term convenience.

Rather than tightly coupling software to hardware, every layer is isolated behind stable interfaces.

This allows:

- Mobile UI improvements without changing hardware code
- Hardware upgrades without rewriting the application
- Easier debugging
- Better testing
- Independent deployment
- Cleaner expansion

As the project evolved from a simple Raspberry Pi camera into a complete remote monitoring platform, this architecture enabled new capabilities to be added without sacrificing stability.

---

# Next Document

**ENGINEERING_DECISIONS.md**

The next document explains *why* every major technology and architectural decision was made, including alternatives that were considered and the tradeoffs involved.
