# Postmortems

> *Every production issue is an opportunity to improve the system—not just fix the symptom.*

TrailPi intentionally treats significant failures as engineering learning opportunities.

Rather than documenting only the final fix, each postmortem captures:

- Incident
- Impact
- Investigation
- Root Cause
- Resolution
- Preventative Improvements
- Lessons Learned

The goal is continuous improvement rather than assigning blame.

---

# Incident 001

## Intermittent Camera Stream Startup Failure

### Severity

Medium

---

## Summary

Occasionally the camera stream failed to become available after a startup request.

From the mobile application the failure appeared as:

- Loading indefinitely
- Missing playlist
- Black video
- Stream unavailable

The failure was intermittent and difficult to reproduce.

---

## Impact

Users could not reliably start remote video streaming.

Remote deployments required additional investigation before the issue could be resolved.

---

## Investigation

Initial investigation focused on:

- Camera permissions
- Apache configuration
- FFmpeg
- Network connectivity

All appeared healthy.

Additional instrumentation revealed inconsistent startup timing between multiple independent processes.

---

## Root Cause

The streaming pipeline consisted of multiple asynchronous stages:

- Camera initialization
- Video encoding
- FFmpeg startup
- Playlist generation
- Segment creation

When one stage completed later than expected, downstream components occasionally attempted to continue before required resources existed.

---

## Resolution

The startup process was redesigned.

Additional validation now confirms:

- Camera process
- FFmpeg
- Playlist creation
- Segment generation
- Startup timing

before the stream is considered healthy.

---

## Preventative Improvements

Added:

- Startup diagnostics
- Runtime health reporting
- Log collection
- Failure reporting
- Better timeout handling

---

## Lessons Learned

Observability solved the problem more effectively than repeated implementation changes.

---

# Incident 002

## Stale Resources Prevented Camera Restart

### Severity

Medium

---

## Summary

Occasionally camera restarts failed after unexpected shutdowns.

---

## Impact

Subsequent streaming attempts failed until manual cleanup occurred.

---

## Investigation

Diagnostics identified:

- Stale lock files
- FIFO files
- Orphaned FFmpeg processes

These resources survived previous sessions.

---

## Root Cause

Unexpected termination bypassed normal cleanup routines.

Future startup attempts incorrectly assumed resources were already available.

---

## Resolution

Startup logic now verifies system state before launching.

Unexpected resources are removed automatically.

---

## Preventative Improvements

Added:

- Process validation
- Lock verification
- FIFO cleanup
- Automatic recovery

---

## Lessons Learned

Reliable startup requires verifying system state rather than assuming successful cleanup.

---

# Incident 003

## Diagnosing Remote Failures Without SSH

### Severity

High

---

## Summary

Remote deployments occasionally experienced failures that could not be investigated immediately because SSH access was unavailable.

---

## Impact

Diagnosis depended upon physical access or manual log collection.

---

## Investigation

Traditional application logs provided insufficient visibility.

More detailed operational diagnostics became necessary.

---

## Root Cause

The platform exposed functionality but very little operational state.

Important runtime information remained inaccessible remotely.

---

## Resolution

A comprehensive diagnostics framework was implemented.

Capabilities include:

- Camera diagnostics
- Hardware diagnostics
- Runtime status
- Historical telemetry
- Service health
- Streaming diagnostics
- Log summaries

---

## Preventative Improvements

Remote diagnostics became a first-class engineering feature.

Many failures can now be investigated directly from the mobile application.

---

## Lessons Learned

Remote systems should expose operational visibility as part of the product.

---

# Incident 004

## Maintaining Architecture During Rapid Growth

### Severity

Low

---

## Summary

As TrailPi expanded, new functionality risked increasing coupling between unrelated components.

---

## Impact

Future maintenance complexity would continue increasing.

---

## Investigation

Several responsibilities were beginning to overlap.

Presentation logic, hardware access, and business logic were becoming increasingly intertwined.

---

## Root Cause

Natural feature growth gradually reduced separation of concerns.

---

## Resolution

The architecture was reorganized into clear layers:

- SwiftUI
- Networking
- CGI
- Business logic
- Linux services
- Hardware

Each layer now owns a well-defined responsibility.

---

## Preventative Improvements

New features are evaluated against the existing architecture before implementation begins.

---

## Lessons Learned

Good architecture prevents entire categories of future defects.

---

# Incident 005

## AI-Generated Code Introduced Architectural Drift

### Severity

Low

---

## Summary

Several AI-generated implementations solved immediate problems but introduced architectural inconsistencies or unnecessary complexity.

---

## Impact

Although the generated code compiled, it occasionally conflicted with existing design principles or modified unrelated behavior.

---

## Investigation

Every generated solution was reviewed before integration.

Several implementations were rejected after evaluating:

- Maintainability
- Separation of concerns
- Existing architecture
- Side effects
- Long-term readability

---

## Root Cause

AI optimizes for producing plausible solutions rather than preserving project-specific architectural decisions.

---

## Resolution

AI became one step within a broader engineering workflow.

Generated implementations are now:

- Reviewed
- Compiled
- Tested
- Validated
- Refined
- Verified on physical hardware

before integration.

---

## Preventative Improvements

Engineering decisions remain driven by system design rather than generated output.

---

## Lessons Learned

AI improves productivity.

Engineering judgment determines software quality.

---

# Continuous Improvement

Every incident improved TrailPi.

Rather than viewing failures as setbacks, they became opportunities to improve:

- Architecture
- Diagnostics
- Observability
- Reliability
- Recovery
- Maintainability

Those improvements continue shaping every new feature added to the platform.

---

# Closing Thoughts

Software engineering is not measured by the absence of bugs.

It is measured by the ability to investigate failures methodically, identify root causes, implement lasting improvements, and continuously strengthen the system.

Every TrailPi postmortem represents another step toward building more reliable software—and becoming a better engineer.
