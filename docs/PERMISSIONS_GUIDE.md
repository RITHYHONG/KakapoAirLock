# macOS Permissions Guide

PresenceGuard requests **only the minimum macOS permissions required** and never attempts to bypass macOS TCC (Transparency, Consent, and Control).

---

## 1. Camera Permission (Required)

- **Why needed**: To capture low-resolution local frames in RAM for Vision face presence detection.
- **Info.plist Key**: `NSCameraUsageDescription`
- **Entitlement**: `com.apple.security.device.camera = true`
- **How it is requested**: Standard `AVCaptureDevice.requestAccess(for: .video)` when monitoring first starts (or via **Settings → Detection → Request Camera Permission**).
- **If Denied or Revoked**:
  - PresenceGuard fails safely into **Camera Permission Denied**, stops trying to capture, and will **not** lock your Mac unexpectedly.
  - To grant access later:
    1. Open **System Settings → Privacy & Security → Camera**.
    2. Enable the toggle next to **PresenceGuard**.
    3. Click **Retry Monitoring** from the PresenceGuard menu bar menu.
  - PresenceGuard also provides a one-click **Open Camera Privacy Settings…** button directly in the Menu Bar and Settings → Detection.

---

## 2. Notifications Permission (Optional)

- **Why needed**: To display optional pre-lock warnings ("Locking Mac in 10s") and camera status alerts.
- **How it is requested**: Standard `UNUserNotificationCenter.requestAuthorization(options: [.alert, .sound])` only when running from an installed `.app` bundle and desktop notifications are enabled.
- **If Denied**: PresenceGuard continues operating normally; menu bar color indicators (Green / Yellow / Red / Gray) still show live status.
- **Manage anytime**: **System Settings → Notifications → PresenceGuard**.

---

## 3. Launch at Login (Optional)

- **Mechanism**: Native `SMAppService.mainApp` (`ServiceManagement` framework).
- **Requirements**: PresenceGuard must be launched from an assembled `.app` bundle (ideally in `/Applications/PresenceGuard.app`).
- **Manage anytime**: Toggle **Settings → General → Launch PresenceGuard at login** or inspect **System Settings → General → Login Items & Extensions**.

---

## 4. Permissions PresenceGuard Does NOT Request

| macOS Permission | Required? | Why Not Needed |
|---|---|---|
| **Accessibility** | **No** | PresenceGuard locks macOS natively instead of simulating keyboard shortcuts (`⌃⌘Q`), and reads HID idle time via IOKit instead of event taps. |
| **Input Monitoring** | **No** | Uses read-only IOKit `IOHIDSystem` (`HIDIdleTime`) without ever observing keystrokes. |
| **Screen Recording** | **No** | Never captures or inspects your display contents. |
| **Full Disk Access / Files** | **No** | Stores only `UserDefaults` preferences and an optional local diagnostic JSON in its own `Application Support/PresenceGuard` folder. |
| **Microphone** | **No** | Audio capture is never configured or requested. |
| **Network / Local Network** | **No** | Operates 100% offline. |
