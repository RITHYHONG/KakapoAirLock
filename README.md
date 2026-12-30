<div align="center">

# KakapoAirLock

**A lightweight, privacy-first, native macOS menu bar utility that detects when you step away from your desk and automatically locks your Mac.**

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-M1%2FM2%2FM3%2FM4-555555?logo=apple&logoColor=white)](https://www.apple.com/mac/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0%20Strict%20Concurrency-F05138?logo=swift&logoColor=white)](https://www.swift.org/)
[![Dependencies](https://img.shields.io/badge/Third--Party%20Dependencies-0-2ea44f)](#architecture)
[![Offline](https://img.shields.io/badge/Processing-100%25%20Local%20%26%20Offline-0969da)](docs/PRIVACY_AND_SECURITY.md)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

*Named after New Zealand's quiet, nocturnal, wide-eyed **kākāpō** — silently keeping watch in normal or dim light and sealing the airlock the moment your workstation is unattended.*

[Quick Start](#-quick-start) •
[Features](#-features) •
[Benchmarks](#-verified-performance-macbook-air-m2-8-gb-ram) •
[Privacy](#-privacy-by-construction) •
[Architecture](#-architecture) •
[Docs](#-documentation)

</div>

---

## Why KakapoAirLock?

Most auto-lock tools rely on cloud services, Bluetooth dongles, heavy Electron runtimes, or intrusive Accessibility/Input Monitoring permissions. **KakapoAirLock** is built from the ground up exclusively with native Apple frameworks (`Swift 6`, `SwiftUI`, `AVFoundation`, `Vision`, `CoreGraphics`, `IOKit`, `ServiceManagement`, `UserNotifications`):

- **Zero third-party dependencies** — pure Swift 6, compiled directly to an arm64 macOS `.app` bundle (**2.5 MB**).
- **100% local & offline** — zero network calls, zero telemetry, zero external APIs.
- **Presence only — never facial recognition** — detects whether *a* face is visible, never *who* it is.
- **Zero-copy RAM-only frames** — camera buffers never touch disk and are released immediately inside an `autoreleasepool`.
- **Native macOS Screen Lock** — triggers Apple's native session lock without simulating keystrokes, logging out, or disturbing open apps.
- **Fails safe by default** — if the camera disconnects, is denied permission, or encounters an error, KakapoAirLock pauses safely and notifies you instead of unexpectedly locking your Mac.

---

## Features

### Native Menu Bar Utility (`LSUIElement`)
Runs quietly in the macOS menu bar with no Dock icon, full Light/Dark mode support, and color + icon-shape status cues:

| Indicator | Symbol | State |
|---|---|---|
| **Green** | `person.fill.checkmark` | Person present at workstation |
| **Yellow** | `person.fill.questionmark` | Absence countdown in progress |
| **Red** | `lock.fill` | Lock imminent (final warning window) or locking |
| **Gray** | `person.slash.fill` | Monitoring paused, disabled, initializing, locked, or paused safely on error |

From the menu bar you can inspect live presence status and remaining countdown, **Start / Stop Monitoring**, **Pause for 5, 15, or 30 Minutes**, **Resume Now**, open **Settings (`⌘,`)**, or **Quit (`⌘Q`)**.

### Smart Presence State Machine
A deterministic, side-effect-free 8-state machine (`initializing`, `present`, `possiblyAway`, `away`, `locking`, `locked`, `paused`, `error`) prevents false locks and camera flicker:
- **Absence Debounce & Return Hysteresis**: Brief head turns, blinks, or single dropped frames never flash warnings or reset countdowns unpredictably.
- **Low-Light Adaptation**: Zero-allocation 64-point Y-plane luminance sampling detects dim rooms and adapts Vision confidence thresholds cleanly.
- **Strictly Bounded Keyboard/Mouse Grace**: Reads macOS `IOHIDSystem` `HIDIdleTime` (zero Accessibility/Input Monitoring permissions!) to offer configurable grace extension (`disabled`, `graceExtension`, `pauseCountdown`) capped by a hard `maxActivityOverrideSeconds` ceiling so vibrating desks or mouse jigglers can never keep an unattended Mac unlocked indefinitely.
- **Automatic Hardware Release & Recovery**: Immediately tears down `AVCaptureSession` (turning the green camera LED **OFF**) whenever macOS locks, sleeps, displays sleep, or monitoring is paused—and resumes cleanly upon unlock/wake.

### Native 5-Tab Settings Dashboard
- **General**: Auto-start monitoring, auto-resume after unlock, native Launch at Login (`SMAppService.mainApp`), desktop & sound notifications, and lock strategy (`Immediate Lock Screen` vs strictly public `pmset displaysleepnow`).
- **Detection**: Automatic built-in/external/Continuity camera selection, absence timeouts (`30s`, `1m`, `3m`, `5m`, `10m`, `15m`), detection frequency (`0.5s`–`5s`), debounce & confirmation frames, bounded HID grace settings, and camera-error safe fallback policy (`Pause and notify` vs opt-in `HID inactivity fallback` for clamshell mode).
- **Privacy**: Live camera hardware status, privacy guarantees overview, and a clearable 200-entry non-sensitive operational log.
- **Diagnostics**: Session-only **Dry-Run Lock Mode** (auto-resets to Off on restart, badged in the Menu Bar), confirmed **Test Screen Lock Now…** button, and live pull-based scalar telemetry (Face Detected, Confidence %, Ambient Light %, HID Idle, Vision Latency, and live App Memory Footprint MB).
- **About**: Build/OS metadata, live frame throttle telemetry, and Settings reset.

---

## Verified Performance (MacBook Air M2, 8 GB RAM)

Measured directly on **Apple M2, 8 GB unified RAM, macOS 26.2, Xcode 26.6 / Swift 6.3.3** via `./scripts/benchmark.sh` (see full report in [docs/BENCHMARK_REPORT.md](docs/BENCHMARK_REPORT.md)):

| Metric | Target | Measured on Apple M2 |
|---|---|---|
| **Release `.app` Bundle Size** | `< 50 MB` | **2.5 MB** (including multi-res Retina `AppIcon.icns`) |
| **Apple Vision Inference Latency (640×480 YUV)** | Off main thread | **3.80 ms** mean / **3.34 ms** P50 / **5.03 ms** P95 |
| **Amortized Vision CPU @ 2.0s interval (default)** | `< 5%` | **~0.13% CPU** (`2.63 ms` CPU time per evaluation) |
| **Amortized Vision CPU @ 1.0s interval** | `< 5%` | **~0.26% CPU** |
| **Active Vision Memory (`phys_footprint`)** | `50–100 MB` | **29.05 MB** (**`0.00 MB`** growth across 40 frames) |
| **25,000-Event State Machine Soak** | Stable, leak-free | **0.017 s** total (`~0.68 µs`/event, `+1.14 MB` delta) |
| **Automated Test Suite** | Comprehensive | **56 / 56 passed** across 15 suites, **0 warnings** |

---

## Privacy by Construction

| Guarantee | Enforcement |
|---|---|
| **No Network Access** | Zero URLSession, socket, analytics, or telemetry code anywhere in the codebase. |
| **No Image or Video Persistence** | `CVPixelBuffer` is evaluated synchronously in RAM inside `autoreleasepool` and returned immediately to AVFoundation's pool. |
| **No Facial Recognition** | Calls only `VNDetectFaceRectanglesRequest` (bounding box + confidence)—never landmarks, faceprints, or embeddings. |
| **No Keystroke or Mouse Capture** | Queries only scalar IOKit `HIDIdleTime` nanoseconds—never installs event taps or reads input contents. |
| **Minimal macOS Permissions** | Requests **Camera** (required) and **Notifications** (optional). Requires **zero** Accessibility, Input Monitoring, Screen Recording, or Full Disk Access permissions. |

---

## Quick Start

### Prerequisites
- **macOS 14.0 (Sonoma) or later** (Apple Silicon recommended)
- **Xcode 16+ / Swift 6.0+**

### 1. Clone the Repository
```bash
git clone https://github.com/RITHYHONG/KakapoAirLock.git
cd KakapoAirLock
```

### 2. Run Automated Tests
```bash
# Fast unit & state-machine test suites (45 tests)
make test-unit

# Full suite including Apple Vision integration & M2 benchmarks (56 tests)
make test
```

### 3. Build, Install & Launch
```bash
# Build signed release .app bundle and install to /Applications
make install

# Launch the menu bar app
open /Applications/PresenceGuard.app
```
*(Or build without installing: `make app && open build/PresenceGuard.app`.)*

### 4. Recommended First-Run Verification (Safe Dry-Run)
1. Grant **Camera** access when macOS prompts on first launch.
2. Open **Menu Bar → Settings… (`⌘,`) → Diagnostics**.
3. Turn on **Enable Dry-Run Lock Mode** (session-only; resets on restart) and set **Absence timeout** to `30 seconds`.
4. Confirm live scalar telemetry updates (`Face detected: Yes`, ambient lighting %, HID idle, RAM MB), then cover the lens or step away to watch **Yellow → Red → Dry-Run simulated lock** turn off the green camera LED cleanly.
5. Turn off **Dry-Run Lock Mode** and click **Test Screen Lock Now…** (or complete a live 30s countdown) to verify native macOS Lock Screen + automatic resume on unlock.

### Build Targets (`Makefile`)
```bash
make build        # Compile Swift package (debug)
make test-unit    # Run unit & state-machine tests
make test         # Run full test & benchmark suite
make app          # Build & ad-hoc sign release .app bundle
make install      # Build release .app and install to /Applications
make benchmark    # Run Apple Silicon latency, CPU, and RAM benchmarks
make release      # Create notarization .zip and .dmg artifacts in dist/
make clean        # Remove .build, build, and dist outputs
```

---

## Architecture

```mermaid
flowchart TD
    App["MenuBarExtra + Settings UI (@MainActor)"] --> Coord["PresenceCoordinator"]
    Coord --> SM["PresenceStateMachine (Pure Deterministic Reducer)"]
    Coord --> Monitor["PresenceMonitor"]
    Monitor --> Cam["CameraManager (AVFoundation Serial Queue)"]
    Monitor --> Vision["VisionProcessor / FaceDetectionService (Throttled Zero-Copy)"]
    Monitor --> HID["ActivityMonitor (Read-Only IOKit HIDIdleTime)"]
    Coord --> Timer["AbsenceTimer (Event-Driven, Zero Idle Polling)"]
    Coord --> Lock["ScreenLockManager (SACLockScreenImmediate + pmset fallback)"]
    Coord --> Session["SessionStateMonitor (DistributedNotification + NSWorkspace + CGSession)"]
    Coord --> Store["SettingsStore (UserDefaults) & ActivityStore (200-entry Ring Buffer)"]
```

*(Note: The Swift package product and `.app` bundle identifier currently ship under the core module name `PresenceGuard` / `PresenceGuardCore` inside this `KakapoAirLock` repository.)*

---

## macOS Permissions

| Permission | Required | Purpose |
|---|---|---|
| **Camera** | Required | Local RAM-only Vision face presence detection (`NSCameraUsageDescription`) |
| **Notifications** | Optional | Pre-lock warnings and safe camera error alerts |
| **Login Items** | Optional | Native `SMAppService.mainApp` Launch at Login |
| **Accessibility / Input Monitoring / Screen Recording** | **Not Required** | Native lock + read-only IOKit `HIDIdleTime` need zero intrusive permissions |

See [docs/PERMISSIONS_GUIDE.md](docs/PERMISSIONS_GUIDE.md) for troubleshooting and revocation recovery details.

---

## Documentation

- [Architecture Guide](docs/ARCHITECTURE.md) — Module layout, Swift 6 concurrency model, threading, and design decisions
- [Configuration Reference](docs/CONFIGURATION.md) — All persisted settings, validation bounds, and supplementary HID modes
- [Test Suite & Verification Results](docs/TEST_RESULTS.md) — Full 56-test coverage matrix and manual hardware checklist
- [Performance Benchmark Report](docs/BENCHMARK_REPORT.md) — Raw Apple M2 latency, CPU, RAM, and soak measurements
- [Privacy & Security Architecture](docs/PRIVACY_AND_SECURITY.md) — Zero-persistence pipeline guarantees and lock safeguards
- [macOS Permissions Guide](docs/PERMISSIONS_GUIDE.md) — TCC Camera, Notifications, and Login Items setup
- [Release & Notarization Guide](docs/RELEASE_AND_NOTARIZATION.md) — Developer ID signing, Hardened Runtime, `notarytool`, and stapling
- [Known Limitations & Roadmap](docs/LIMITATIONS_AND_ROADMAP.md) — Honest constraints and planned v1.1 enhancements

---

## Roadmap

- [ ] Upper-body presence fallback (`VNDetectHumanRectanglesRequest`) for dual-monitor and looking-away resilience
- [ ] Automatic suppression during video calls and full-screen presentations
- [ ] Trusted Wi-Fi network profiles (relaxed timeout at home, strict 30s in public)
- [ ] Signed & notarized GitHub Releases + Homebrew Cask formula

---

## Contributing & Security

- Contributions are welcome! Read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request.
- To report a security or privacy concern responsibly, see [SECURITY.md](SECURITY.md).
- Release history is tracked in [CHANGELOG.md](CHANGELOG.md).

---

## License

Released under the [MIT License](LICENSE). Copyright © 2026 Rithy Hong.
