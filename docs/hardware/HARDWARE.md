# Hardware Architecture

> *TrailPi integrates hardware and software into a single production-style remote monitoring platform.*

---

# Overview

TrailPi was designed around the idea that software should not simply control hardware—it should understand it.

Every hardware component was selected to provide meaningful functionality while supporting the platform's goals of reliability, observability, maintainability, and remote operation.

Unlike many Raspberry Pi projects that simply connect components together, TrailPi intentionally abstracts hardware behind well-defined software interfaces.

This allows hardware to evolve independently from the mobile application while preserving a clean architecture.

---

# Complete Hardware Architecture

```text
                     Solar Panel
                          │
                          ▼
                    Voltaic V50
                          │
                    USB-C Power
                          │
                          ▼
                 Raspberry Pi 4
          ┌────────────┼────────────┐
          │            │            │
          ▼            ▼            ▼
    Camera Module   Witty Pi 4   Sixfab LTE
          │            │            │
          │            │            ▼
          │            │      Cellular Network
          │            │
          ▼            ▼
      Bright Pi   DS18B20 Sensor
          │
          ▼
      IR Illumination

GPIO Expansion

├── Relay Module
├── PWM Fan
├── RGB Heartbeat
└── Future Sensors
```

---

# System Components

## Raspberry Pi 4

The Raspberry Pi serves as the primary compute platform.

Responsibilities include:

- Running Linux
- Hosting Apache
- Executing CGI services
- Managing hardware
- Running systemd services
- Capturing video
- Collecting telemetry
- Processing diagnostics

---

## Camera Module 3 NoIR

Purpose

Primary imaging system.

Capabilities

- Live HLS streaming
- High-resolution still images
- Video recording
- Infrared operation
- Autofocus
- Remote diagnostics

Software Components

- rpicam-vid
- rpicam-still
- FFmpeg
- Apache
- SwiftUI Player

---

## Bright Pi

Purpose

Nighttime illumination.

Features

- Infrared LEDs
- White LEDs
- Adjustable intensity
- Day/Night presets
- Remote control

Integrated through authenticated CGI endpoints.

---

## DS18B20

Purpose

Ambient enclosure monitoring.

Measures

- Internal enclosure temperature
- Fan control input
- Thermal trend analysis

Future Uses

Predictive thermal management.

---

## PWM Fan

Purpose

Actively cool the enclosure.

Capabilities

- PWM speed control
- RPM monitoring
- Automatic mode
- Manual mode
- Fault detection

Diagnostic Information

- RPM
- Duty cycle
- Temperature
- Health status

---

## Relay

Purpose

Remote switching.

Examples

- Power control
- Lighting
- Auxiliary hardware

Features

- ON
- OFF
- Pulse
- Status reporting

---

## Witty Pi 4

Purpose

Power management.

Capabilities

- Safe shutdown
- Scheduled startup
- Battery monitoring
- RTC
- Temperature monitoring

Future expansion includes intelligent power scheduling based on battery state and environmental conditions.

---

## Sixfab LTE

Purpose

Remote connectivity.

Capabilities

- LTE data
- SMS
- Cellular diagnostics
- Remote deployment
- Signal reporting

Benefits

TrailPi remains accessible without local Wi-Fi.

---

## RGB Heartbeat LED

Purpose

Visual health indicator.

Displays

- System startup
- Heartbeat
- Error conditions
- Status

Designed to provide immediate visual feedback during deployment and troubleshooting.

---

# GPIO Allocation

| GPIO | Purpose |
|-------|---------|
| GPIO 5 | Heartbeat LED (Red) |
| GPIO 6 | Heartbeat LED (Green) |
| GPIO 13 | Heartbeat LED (Blue) |
| GPIO 18 | PWM Fan |
| GPIO 23 | DS18B20 Temperature Sensor |
| GPIO 24 | Relay Module |
| I²C | Bright Pi |
| CSI | Camera Module 3 |

GPIO assignments may evolve as additional hardware is integrated.

---

# Thermal Architecture

```text
Cool Air Intake
        │
        ▼
+----------------------+
|                      |
|   Raspberry Pi       |
|                      |
|  LTE Modem           |
|                      |
|        Fan           |
|         │            |
|         ▼            |
|      Exhaust         |
+----------------------+
```

Thermal goals:

- Positive airflow
- Even cooling
- Prevent thermal throttling
- Protect LTE modem
- Protect battery
- Maintain enclosure temperature

---

# Power Architecture

```text
Solar Panel
      │
      ▼
Voltaic V50
      │
      ▼
USB-C
      │
      ▼
Witty Pi
      │
      ▼
Raspberry Pi
      │
      ├── Camera
      ├── LTE
      ├── Fan
      ├── Relay
      ├── Bright Pi
      └── Sensors
```

Power priorities

1. Stable operation
2. Battery protection
3. Remote recovery
4. Safe shutdown
5. Automatic startup

---

# Software Interaction

Every hardware component is controlled indirectly.

```text
SwiftUI

↓

HTTPS

↓

Apache

↓

CGI

↓

Python

↓

Linux

↓

GPIO / I²C / CSI
```

This architecture provides:

- Better security
- Cleaner testing
- Easier maintenance
- Hardware abstraction

---

# Diagnostic Architecture

Every hardware component reports operational status.

Examples include

Camera

- Running
- Streaming
- Recording
- Diagnostics

Fan

- RPM
- PWM
- Temperature
- Faults

Relay

- Current state
- Last command

Temperature

- Ambient
- CPU

LTE

- Signal
- Connectivity

Heartbeat

- Online
- Offline
- Timing

---

# Design Decisions

The hardware architecture follows several guiding principles.

## Modular

Hardware should be replaceable without redesigning the application.

---

## Observable

Every component should expose useful diagnostics.

---

## Serviceable

Failures should be diagnosable remotely.

---

## Expandable

Unused GPIO remains available for future hardware.

---

## Reliable

Power and thermal management should protect the system during unattended operation.

---

# Future Hardware

Potential future expansion includes

- Humidity sensor
- Air quality sensor
- GPS
- Weather station
- Wind sensor
- Rain gauge
- Additional cameras
- LoRa radio
- Satellite modem
- Battery fuel gauge
- Digital I/O expansion
- CAN bus
- RS-485
- Industrial sensors

The software architecture was intentionally designed to accommodate future hardware with minimal changes.

---

# Hardware Lessons Learned

Developing TrailPi reinforced several important engineering principles.

- Hardware and software should evolve independently.
- Diagnostics are as important as functionality.
- Reliable wiring is part of software engineering.
- Thermal management should be designed rather than added later.
- Remote deployments demand thoughtful power management.
- Physical systems require validation beyond successful compilation.

---

# Closing Thoughts

TrailPi demonstrates that effective software engineering extends beyond writing code.

Reliable systems emerge from thoughtful integration of software, hardware, networking, power management, diagnostics, and operational design.

Every hardware decision in TrailPi supports a larger architectural objective:

Build a system that is understandable, maintainable, observable, and dependable in real-world deployments.

The hardware exists to support the software.

The software exists to make the hardware reliable.

Together, they form a cohesive engineering platform that continues to evolve through disciplined design and continuous learning.
