# PresenceGuard Privacy & Security Architecture

## 1. Core Privacy Guarantees

PresenceGuard is engineered so privacy guarantees hold **by construction**, not merely by policy:

| Privacy Property | Implementation Guarantee |
|---|---|
| **100% Local Processing** | Uses only local Apple Vision (`VNDetectFaceRectanglesRequest`). Zero network sockets, zero URLSession calls, zero analytics SDKs, zero cloud dependencies. |
| **Zero Image / Video Storage** | `CVPixelBuffer` frames are consumed synchronously inside `autoreleasepool` on `com.presenceguard.camera.output` and immediately returned to AVFoundation's buffer pool. No `UIImage`/`NSImage`/`CGImage`/`Data` encoding or disk writes exist anywhere in the camera or detection modules. |
| **No Facial Recognition or Biometrics** | Only calls `VNDetectFaceRectanglesRequest` (bounding box + confidence). Never extracts facial landmarks, faceprints, embeddings, or user identities. |
| **No Keystroke or Mouse Logging** | Supplementary input detection queries only IOKit `IOHIDSystem`'s scalar `HIDIdleTime` (nanoseconds since last input). Never installs event taps, never reads keys, never tracks cursor coordinates. |
| **Hardware Release When Inactive** | `CameraManager.stop()` stops `AVCaptureSession`, removes all inputs and outputs, detaches the sample delegate, and nils the session so the macOS hardware green camera LED turns **OFF** immediately when locked, paused, sleeping, or in error state. |
| **Minimal Non-Sensitive Storage** | Stores only user preferences (`UserDefaults`) and an optional bounded 200-entry operational status log (`diagnostics.json`) containing timestamps and state names only. |

---

## 2. Security Controls & Safe Failure Design

### 2.1 Screen Lock Safety
- **Never logs out, shuts down, or restarts macOS**: `LoginFrameworkLockExecutor` calls only `SACLockScreenImmediate`; `DisplaySleepLockExecutor` invokes `/usr/bin/pmset` with hardcoded argument `["displaysleepnow"]` (no shell invocation, no string interpolation, no user-controlled CLI arguments).
- **Anti-loop & Concurrency Safeguards**:
  - Pre-checks `CGSessionCopyCurrentDictionary()["CGSSessionScreenIsLocked"]` to avoid locking an already-locked session.
  - Enforces a single-flight lock (`OSAllocatedUnfairLock`) so overlapping requests cannot double-fire.
  - Enforces a 10-second cooldown window between lock attempts.
  - Transitions lock failures safely to `.error(.screenLockFailed)` without tight retry loops.

### 2.2 Safe Failure on Sensor Errors
If the camera permission is denied/restricted, the webcam is unplugged, another app interrupts capture, initialization times out, or Vision fails 3 consecutive times:
- PresenceGuard **does NOT assume the user left**.
- Camera resources are released immediately.
- Monitoring enters `.error` and notifies the user safely.
- Only if the user explicitly opts into **Fall back to keyboard/mouse inactivity** (`hidInactivityFallback`) will PresenceGuard fall back to locking after a full `absenceTimeout` of genuine HID inactivity during a recoverable camera outage.

### 2.3 Bounded Supplementary Activity Override
Keyboard/mouse activity can defer or pause absence detection **only up to `maxActivityOverrideSeconds`** (default 60s, max 300s) after a face disappears. This prevents mouse jigglers, desk vibrations, or unattended peripherals from keeping an unattended Mac unlocked indefinitely.

### 2.4 Configuration Hardening
All numeric preferences deserialized from `UserDefaults` pass through `PresenceConfiguration.validated()`, clamping intervals, thresholds, debounce durations, and confirmation counts to safe ranges so tampered or corrupted plist values cannot cause CPU spin loops or zero-second instant lock loops.

---

## 3. Packaging & Sandbox Tradeoff Transparency

PresenceGuard ships with **Hardened Runtime** entitlements (`Resources/PresenceGuard.entitlements`) requesting `com.apple.security.device.camera` and is designed for **direct notarized distribution** (outside the Mac App Store).

Why App Sandbox is intentionally disabled for direct distribution:
- Calling Apple's immediate screen lock mechanism (`SACLockScreenImmediate` or spawning `/usr/bin/pmset displaysleepnow`) is restricted inside a Mac App Store App Sandbox container.
- PresenceGuard compensates by maintaining a zero-network footprint, strict entitlements (camera only), zero third-party dependencies, and notarization with Apple's Hardened Runtime.
