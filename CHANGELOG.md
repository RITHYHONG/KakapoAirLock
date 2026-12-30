# Changelog

All notable changes to **KakapoAirLock** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-12-30

### Added
- **Foundation (M1)**: Native Swift 6 macOS menu bar app (`LSUIElement`), versioned JSON `SettingsStore` with range validation, bounded 200-entry non-sensitive `ActivityStore`, and release `.app` bundle builder (`scripts/build-app.sh`).
- **Camera Integration (M2)**: AVFoundation device discovery (built-in, external, Continuity Camera), `640×480` native YUV420 capture, hardware FPS capping, standard TCC permission manager, hot-plug connect/disconnect, interruption handling, init timeout, and complete hardware teardown on stop.
- **On-Device Face Presence Detection (M3)**: Zero-copy Apple Vision `VNDetectFaceRectanglesRequest` (Revision 3) reused inside `autoreleasepool`, monotonic frame throttling, 64-point zero-allocation Y-plane low-light luminance estimation, and automatic CPU compute-device fallback.
- **Deterministic Presence State Machine (M4)**: Pure 8-state reducer with absence debounce, return confirmation hysteresis, strictly bounded IOKit `HIDIdleTime` supplementary signals (no Accessibility/Input Monitoring permissions), event-driven `AbsenceTimer`, safe error fallbacks, and sleep/wake/lock lifecycle handling.
- **Native macOS Screen Lock & Session Monitoring (M5)**: Safeguarded `ScreenLockManager` (`SACLockScreenImmediate` primary + public `/usr/bin/pmset displaysleepnow` fallback, already-locked pre-check, single-flight lock, 10s cooldown, `CGSession` verification), `SessionStateMonitor`, and native `SMAppService.mainApp` Launch at Login.
- **Production Menu Bar & Settings UI (M6)**: Color + icon-shape Menu Bar indicators (Green/Yellow/Red/Gray), Pause (5/15/30 min) and Resume controls, native 5-tab Settings window (`General`, `Detection`, `Privacy`, `Diagnostics`, `About`), and `UNUserNotificationCenter` alerts.
- **Live Diagnostics, Dry-Run Mode & Release Tooling (M7)**: Session-only Dry-Run Lock Mode, confirmed manual lock test, pull-based live scalar telemetry (`ProcessMetricsSampler` `phys_footprint` MB, Vision latency, lighting, HID idle), native Retina `AppIcon.icns` generator, `/Applications` install script (`make install`), release notarization packager (`scripts/package-release.sh`), benchmark suite (`scripts/benchmark.sh`), and full project documentation (`docs/`).
