# Engineering Decisions

> *Good engineering is rarely about choosing the "best" technology. It is about understanding tradeoffs and selecting the solution that best fits the problem.*

TrailPi was intentionally designed through a series of engineering decisions rather than technology-first choices.

Every major component was selected after considering simplicity, maintainability, reliability, observability, and long-term extensibility.

This document explains the reasoning behind those decisions.

---

# Guiding Philosophy

Every design decision was evaluated against the same questions.

- Does this simplify the architecture?
- Can it be debugged remotely?
- Is it maintainable?
- Does it reduce coupling?
- Does it improve observability?
- Does it increase reliability?
- Can future features be added cleanly?

Technology was always secondary to architecture.

---

# Why SwiftUI?

## Decision

Develop the mobile application using SwiftUI.

---

## Alternatives Considered

- UIKit
- Flutter
- React Native
- Xamarin

---

## Why SwiftUI?

SwiftUI provided:

- Native performance
- Modern declarative UI
- Excellent Apple ecosystem integration
- Rapid iteration
- Excellent support for charts and state management
- Reduced boilerplate

Because TrailPi targets Apple devices exclusively, cross-platform frameworks would have increased complexity without providing meaningful benefits.

---

# Why Raspberry Pi?

## Decision

Use Raspberry Pi as the hardware platform.

---

## Alternatives

- ESP32
- Arduino
- Jetson Nano
- Orange Pi

---

## Why Raspberry Pi?

TrailPi required:

- Linux
- Python
- Apache
- HLS streaming
- Camera support
- Networking
- LTE
- Systemd
- Cloud services

Raspberry Pi provides a mature Linux ecosystem capable of supporting all of these simultaneously.

---

# Why Apache CGI?

## Decision

Expose hardware functionality through CGI endpoints.

---

## Alternatives

- Flask
- FastAPI
- Node.js
- Go
- Rust

---

## Why CGI?

The workload is lightweight.

Each request performs a small, well-defined task.

CGI offered:

- Simplicity
- Excellent Apache integration
- Small attack surface
- Easy deployment
- Easy debugging
- Minimal runtime dependencies

For this project's scale, simplicity outweighed the benefits of a larger web framework.

---

# Why JSON?

JSON became the standard communication format between the Pi and iOS application.

Reasons:

- Lightweight
- Human-readable
- Easy debugging
- Native Swift support
- Native Python support

---

# Why REST-style Endpoints?

Hardware operations naturally map to individual resources.

Examples:

```text
camera

relay

fan

metrics

heartbeat

diagnostics
```

This keeps interfaces predictable and reduces coupling between the client and server.

---

# Why Cloudflare Tunnel?

## Problem

The Raspberry Pi operates remotely over LTE.

Traditional port forwarding was undesirable.

---

## Alternatives

VPN

Reverse SSH

Dynamic DNS

WireGuard

---

## Decision

Cloudflare Tunnel

Reasons:

- HTTPS by default
- No inbound ports
- Easy deployment
- Automatic TLS
- Reliable remote access

---

# Why HLS?

TrailPi streams live video.

Alternatives included:

MJPEG

RTSP

WebRTC

Raw TCP

---

## Decision

HTTP Live Streaming

Reasons:

- Native Apple support
- Reliable over LTE
- Standard HTTP
- Firewall friendly
- Good playback resilience

Although latency is higher than WebRTC, reliability was considered more important.

---

# Why Python?

Python handles most backend logic.

Reasons:

- Excellent Raspberry Pi support
- Large ecosystem
- Readability
- Fast development
- Mature hardware libraries

Python allowed rapid development without sacrificing maintainability.

---

# Why Bash?

Bash is used where shell scripting is the simplest solution.

Examples:

- Service management
- Installation
- Deployment
- Recovery
- System configuration

Complex application logic intentionally remains outside shell scripts.

---

# Why Systemd?

Long-running processes are managed using systemd.

Reasons:

- Automatic restart
- Logging
- Dependency management
- Startup ordering
- Service monitoring

Using systemd eliminates the need for custom process managers.

---

# Why Modular Services?

Each major capability exists independently.

Examples:

Camera

Heartbeat

Metrics

Relay

Fan

Temperature

Diagnostics

Each module can:

- Restart independently
- Fail independently
- Be tested independently

This minimizes cascading failures.

---

# Why Observability?

One of the most important decisions was treating observability as a product feature rather than a debugging aid.

TrailPi includes:

- Structured logs
- Runtime diagnostics
- Health reporting
- Historical telemetry
- Hardware diagnostics
- Failure detection

The goal is to make failures understandable before they become critical.

---

# Why Historical Metrics?

Instantaneous values rarely explain system behavior.

Historical metrics allow trends to be identified, including:

- Temperature changes
- CPU load
- Battery state
- Heartbeat health
- Thermal behavior

This improves troubleshooting and supports long-term analysis.

---

# Why Authentication Headers?

Hardware endpoints should never be publicly accessible.

TrailPi validates requests using a shared secret transmitted in a custom HTTP header.

Benefits include:

- Simple implementation
- No credentials in URLs
- Easy server-side validation
- Reduced exposure

Future versions may adopt stronger authentication methods while preserving the existing interface.

---

# Why AI-Assisted Development?

AI accelerated development throughout TrailPi.

However, every generated solution was treated as a proposal rather than production-ready code.

Each implementation was:

- Reviewed
- Compiled
- Tested
- Validated
- Profiled
- Verified on physical hardware

AI improved productivity.

Engineering judgment remained essential.

---

# Why Incremental Development?

Large rewrites introduce unnecessary risk.

TrailPi evolved through small, validated improvements.

Each change was:

- Implemented
- Tested
- Reviewed
- Verified

before becoming part of the production system.

This reduced regressions while allowing the platform to evolve continuously.

---

# Lessons Learned

Several engineering principles emerged throughout development.

## Simplicity Scales Better

Simple systems are easier to debug.

---

## Observability Saves Time

Better diagnostics often solve problems faster than writing more code.

---

## Reliability Beats Cleverness

Predictable software is more valuable than sophisticated software.

---

## Architecture Matters

Many difficult bugs originated from architectural issues rather than programming mistakes.

Improving architecture often eliminated entire classes of future problems.

---

## Continuous Learning

TrailPi intentionally crossed multiple engineering disciplines.

Every unfamiliar technology became an opportunity to become a better engineer.

That philosophy remains the project's most important design decision.

---

# Final Decision

The most significant engineering decision was not choosing Swift, Python, Apache, or Raspberry Pi.

It was intentionally choosing a project that required learning beyond my existing experience.

Every technical decision that followed was guided by a single objective:

**Build a reliable system while becoming the engineer capable of building it.**
