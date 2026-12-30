# PresenceGuard Configuration Reference

Settings are persisted locally in `UserDefaults` under the versioned JSON key `com.presenceguard.configuration.v1` (`SettingsStore`). Every loaded configuration passes through `PresenceConfiguration.validated()` to clamp all numeric values into safe operating bounds and recover automatically to defaults if stored data is corrupted.

---

## Persisted Settings

| Setting | Key | Default | Valid Values / Bounds | Description |
|---|---|---|---|---|
| **Monitoring Enabled** | `isMonitoringEnabled` | `true` | `Bool` | Master enabled state persisted across launches. |
| **Absence Timeout** | `absenceTimeout` | `3 minutes` (`180`) | `30s`, `1m`, `3m`, `5m`, `10m`, `15m` | Duration of the Possibly Away countdown before locking macOS. |
| **Detection Interval** | `detectionIntervalSeconds` | `2.0` | Presets: `0.5s`, `1s`, `2s`, `3s`, `5s` (clamped `0.5...10.0`) | Minimum interval between Vision evaluations. Higher values reduce power usage. |
| **Selected Camera** | `selectedCameraID` | `nil` (Automatic) | `nil` or `AVCaptureDevice.uniqueID` | `nil` prefers built-in camera, then external, then Continuity Camera. |
| **Supplementary Activity Mode** | `supplementaryActivityMode` | `graceExtension` | `disabled`, `graceExtension`, `pauseCountdown` | Controls how keyboard/mouse HID idle time interacts with missing-face detection. |
| **Max Activity Override** | `maxActivityOverrideSeconds` | `60.0` | Presets: `30s`, `60s`, `2m`, `5m` (clamped `15...300`) | Hard upper bound preventing keyboard/mouse activity from indefinitely overriding missing-camera detection. |
| **Recent Activity Threshold** | `recentActivityThresholdSeconds` | `5.0` | Clamped `1.0...30.0` | Maximum HID idle seconds considered "recent user input". |
| **Absence Debounce** | `absenceDebounceSeconds` | `3.0` | Presets: `2s`, `3s`, `5s`, `8s` (clamped `1.0...15.0`) | Sustained face-absence duration (minimum 2 consecutive misses) before entering Possibly Away. |
| **Return Confirmation Frames** | `presenceConfirmationFrames` | `1` | `1...3` (clamped `1...5`) | Consecutive positive face detections required to cancel an active countdown. |
| **Minimum Face Confidence** | `minFaceConfidence` | `0.45` | Clamped `0.10...0.95` | Minimum Apple Vision confidence for normal lighting (automatically relaxed slightly in low light). |
| **Launch at Login** | `launchAtLogin` | `false` | `Bool` | Synchronizes with `SMAppService.mainApp` when running from an installed `.app` bundle. |
| **Start Monitoring Automatically** | `startMonitoringAutomatically` | `true` | `Bool` | Begins monitoring automatically when PresenceGuard launches. |
| **Auto-Resume After Unlock** | `autoResumeAfterUnlock` | `true` | `Bool` | Restarts monitoring automatically after the user unlocks macOS. |
| **Desktop Notifications** | `showDesktopNotifications` | `true` | `Bool` | Displays native macOS banners for imminent lock warnings, camera errors, and recovery. |
| **Notification Sounds** | `enableSoundNotifications` | `false` | `Bool` | Plays default macOS notification sound with desktop notifications. |
| **Screen Lock Method** | `screenLockMethod` | `immediate` | `immediate`, `displaySleepOnly` | `immediate` uses `SACLockScreenImmediate` with `pmset` fallback; `displaySleepOnly` uses strictly `/usr/bin/pmset displaysleepnow`. |
| **Camera Error Fallback** | `cameraErrorFallback` | `pauseAndNotify` | `pauseAndNotify`, `hidInactivityFallback` | `pauseAndNotify` never locks on camera failure; `hidInactivityFallback` opts into HID idle timeout during camera outages (e.g., video calls or clamshell mode). |
| **Startup Grace Period** | `startupGraceSeconds` | `5.0` | Clamped `2.0...30.0` | Initial grace window after starting monitoring when no face is immediately in view. |

---

## Understanding Supplementary Signal Behavior

A missing face does not always mean the user left the desk (e.g., reading a document, looking at a secondary display, or briefly blocking the lens).

1. **`disabled` (Camera only)**: Strictly relies on face visibility. Best for high-security desks where unattended mice/keyboards should never delay locking.
2. **`graceExtension` (Recommended default)**: While recent HID activity (`<= 5s` idle) occurs, entering Possibly Away is deferred—but **strictly capped** at `maxActivityOverrideSeconds` (default 60s) from when the face disappeared. Once that window expires, the absence countdown starts even if mouse activity continues (preventing vibrating desks or mouse jigglers from keeping the Mac unlocked indefinitely).
3. **`pauseCountdown`**: Enters Possibly Away normally after debounce, then allows recent HID input to pause the active countdown for up to `maxActivityOverrideSeconds` cumulative seconds before resuming.

---

## Diagnostic Storage

Non-sensitive operational events (launch, state transitions, camera errors, lock triggers) are stored in a bounded 200-entry ring buffer at:

`~/Library/Application Support/PresenceGuard/diagnostics.json`

This file contains **only** timestamps, categories, and human-readable status messages—never images, pixel buffers, face coordinates, or keystrokes. It can be cleared anytime from **Settings → Privacy → Clear Diagnostic Log**.
