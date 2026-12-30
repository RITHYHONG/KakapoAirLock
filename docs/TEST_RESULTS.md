# PresenceGuard Test Suite & Verified Results

## 1. Automated Test Execution Summary

Executed on **Apple M2, 8 GB RAM, macOS 26.2 (Build 25C56), Xcode 26.6 / Swift 6.3.3** using Swift Testing (`swift test`):

- **Total Tests Executed**: **56 tests across 15 suites**
- **Passed**: **56 / 56 (100%)**
- **Failed**: **0**
- **Compiler Warnings (Swift 6 strict concurrency)**: **0**

---

## 2. Suite-by-Suite Coverage Matrix

| Target / Suite | Tests | Scope Verified |
|---|---|---|
| **PresenceGuardUnitTests** | | |
| `ConfigurationAndSettingsTests` | 7 | Privacy-first defaults, range clamping on invalid configs, `UserDefaults` persistence across fresh instances, corrupted JSON recovery, reset-to-defaults, countdown formatting, Green/Yellow/Red/Gray indicator mapping |
| `ActivityStoreTests` | 1 | 200-entry ring buffer eviction, atomic JSON persistence, clear & file cleanup |
| `CameraModuleTests` | 6 | Built-in camera priority, explicit ID selection, missing/disconnected device filtering, denied & restricted permission handling, clean `stop()` state reset |
| `FaceDetectionTests` | 4 | Monotonic frame throttling (42 incoming frames → 3 evaluated at 2s interval), YUV & BGRA luminance accuracy, `resetThrottle()`, main-thread execution guard |
| `PresenceCoordinatorTests` | 5 | Full DI end-to-end coordinator lifecycle, live IOKit `ActivityMonitor` probe, session-only Dry-Run lock suppression + restart reset, manual screen lock test (Dry-Run vs live), `ProcessMetricsSampler` positive MB footprint |
| `ScreenLockManagerTests` | 7 | Already-locked pre-check, primary execution + session lock verification, 10s cooldown loop prevention, automatic fallback (`immediate` → `pmset`), `displaySleepOnly` strict mode, double-failure graceful error, unbundled `LoginItemManager` safety |
| `UISafetyTests` | 2 | Menu bar `NSImage` generation for all 4 indicator colors, unbundled `NotificationManager` safety |
| **PresenceGuardStateMachineTests** | | |
| `PresenceStateMachineTests` | 12 | Full happy path, face-return hysteresis (`presenceConfirmationFrames = 2`), bounded `graceExtension` anti-indefinite override, bounded `pauseCountdown`, temporary pause expiry (including expiry while locked), safe camera error failure & auto-recovery, opt-in HID fallback, no-face startup grace, repeated Vision error threshold, sleep/wake lock awareness, lock failure without retry loop, Dry-Run lock simulation clean pause & camera release |
| `StateMachineBootstrapTests` | 1 | `PresenceState.isCameraRequired` invariants |
| **PresenceGuardIntegrationTests** | | |
| `CameraIntegrationTests` | 2 | Real AVFoundation device discovery on MacBook Air M2 (`FaceTime HD Camera`), real `AVCaptureDevice.authorizationStatus(for: .video)` query |
| `VisionPipelineIntegrationTests` | 2 | Real Apple Vision `VNDetectFaceRectanglesRequestRevision3` off-main-thread execution on dark/bright `640×480` YUV420 buffers + 10-frame reused-request stability |
| `SystemIntegrationTests` | 2 | Real `CGSessionCopyCurrentDictionary()` query + observer attach/detach, non-destructive `dlopen`/`dlsym` probe confirming `SACLockScreenImmediate = true` and `/usr/bin/pmset = true` on macOS 26.2 |
| `IntegrationBootstrapTests` | 1 | `SystemClock` monotonic uptime verification |
| **PresenceGuardPerformanceTests** | | |
| `PresencePerformanceTests` | 3 | 25,000-event state machine soak test, `AbsenceTimer` zero-leak cancellation, 40-frame Apple Vision latency/CPU/`phys_footprint` benchmark |
| `PerformanceBootstrapTests` | 1 | Settings validation overhead check |

---

## 3. Honest Verification Boundaries (Manual Hardware Tests Required)

Per engineering policy, automated tests intentionally do **not** claim coverage for two interactive OS actions that require live user presence/consent:

1. **Live Camera Frame Capture After TCC Grant**: `AVCaptureDevice.DiscoverySession` confirmed the local `FaceTime HD Camera` is discoverable and `authorizationStatus` reported `Not Requested`. Live webcam capture with a real human stepping into and out of frame must be tested interactively after launching `build/PresenceGuard.app` and clicking **Allow** on the macOS Camera permission dialog.
2. **Actual Desktop Screen Lock Execution**: `dlopen`/`dlsym` verified `SACLockScreenImmediate` resolves on macOS 26.2 arm64 and `/usr/bin/pmset` is executable, and all `ScreenLockManager` safeguards were verified via injected executors. Invoking an actual desktop lock was intentionally avoided during automated test execution so the active session is not locked mid-run.

### Recommended Manual End-to-End Verification Checklist
1. Install and launch from Terminal: `make install && open /Applications/PresenceGuard.app`, then click **Allow** on the macOS Camera permission prompt.
2. Open **Menu Bar → Settings… (`⌘,`) → Diagnostics** and confirm live scalar telemetry updates smoothly (Face Detected: `Yes`, Confidence %, Ambient Light %, HID Idle seconds, Vision latency ms, and App memory footprint MB).
3. Enable **Dry-Run Lock Mode** (session-only) and verify the Menu Bar shows `Mode: Dry-Run Active (Lock Simulated)`.
4. Set **Absence timeout** to `30 seconds` in **Settings → Detection**, step away (or cover the camera without moving mouse/keyboard), and verify **Yellow → Red → Dry-Run simulated lock** fires cleanly while the green camera LED turns **OFF** (and `Simulated locks this session` increments to `1`).
5. Disable **Dry-Run Lock Mode**, click **Resume Monitoring**, and either click **Test Screen Lock Now…** or complete a real 30-second countdown to verify macOS Lock Screen activates cleanly without logging out and the green camera LED turns **OFF**.
6. Unlock macOS via Touch ID / password and confirm PresenceGuard automatically resumes monitoring and returns to **Green**.
7. Test **Pause for 5 Minutes** from the menu bar and confirm the green camera LED turns **OFF** immediately.
