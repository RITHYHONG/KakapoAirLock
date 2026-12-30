# PresenceGuard Architecture

## 1. Design Principles

1. **Deterministic Core**: All presence transitions, debounce windows, recovery hysteresis, bounded keyboard/mouse grace overrides, pause timers, sleep/wake recovery, and error fallbacks live inside a pure, side-effect-free `PresenceStateMachine`.
2. **Zero-Copy, Privacy-First Media Pipeline**: `CVPixelBuffer` frames from `AVFoundation` are consumed synchronously on a background `.utility` serial queue inside `autoreleasepool` and never leave that scope.
3. **Swift 6 Strict Concurrency**: UI, coordinator state, and event-driven timers isolate to `@MainActor`; AVFoundation session management runs on `com.presenceguard.camera.session`; sample buffer callbacks run on `com.presenceguard.camera.output`; shared mutable flags use `OSAllocatedUnfairLock`.
4. **Fail-Safe Reliability**: Camera errors, interruptions, disconnections, or Vision failures never trigger unexpected screen locks by default.

---

## 2. Module Map

```text
Sources/
├── PresenceGuardCore/                 # Testable native library target
│   ├── Core/
│   │   ├── Clock.swift                # Injectable wall & monotonic clock protocol
│   │   ├── Configuration.swift        # Codable settings schema + clamping validation
│   │   ├── PresenceError.swift        # Typed recoverable & non-recoverable errors
│   │   ├── PresenceState.swift        # 8-state enum + MenuBarIndicator mapping
│   │   ├── PresenceStateMachine.swift # Pure reducer: (Input, Time) -> (State, [Effect])
│   │   └── PresenceCoordinator.swift  # @MainActor @Observable effect executor
│   ├── Camera/
│   │   ├── CameraConfiguration.swift  # CameraDeviceInfo & efficient 640x480 YUV profile
│   │   ├── CameraPermissionManager.swift # Standard AVFoundation TCC permission wrapper
│   │   └── CameraManager.swift        # AVFoundation session lifecycle & hot-plug observers
│   ├── Detection/
│   │   ├── DetectionResult.swift      # Privacy-safe scalar output + telemetry metrics
│   │   ├── VisionProcessor.swift      # Reused VNDetectFaceRectanglesRequest + strided Y-luma
│   │   └── FaceDetectionService.swift # Monotonic frame throttling + backpressure guard
│   ├── Monitoring/
│   │   ├── ActivityMonitor.swift      # Read-only IOKit HIDIdleTime (+ CGEventSource fallback)
│   │   ├── AbsenceTimer.swift         # Event-driven countdown, pause-resume & grace tasks
│   │   └── PresenceMonitor.swift      # Facade uniting Camera, Vision, and ActivityMonitor
│   ├── System/
│   │   ├── ScreenLockManager.swift    # Safeguarded SACLockScreenImmediate + pmset fallback
│   │   ├── SessionStateMonitor.swift  # DistributedNotification + NSWorkspace + CGSession
│   │   └── LoginItemManager.swift     # SMAppService.mainApp native Launch at Login
│   ├── Storage/
│   │   ├── SettingsStore.swift        # UserDefaults JSON store with schema validation
│   │   └── ActivityStore.swift        # Bounded 200-entry non-sensitive diagnostic ring buffer
│   └── UI/
│       ├── MenuBar/                   # MenuBarIconRenderer, MenuBarStatusView
│       ├── Settings/                  # SettingsWindowView, General, Detection, Privacy, About
│       ├── Components/                # DurationFormatter, StatusBadge, DiagnosticRow
│       └── Notifications/             # NotificationManager (UNUserNotificationCenter)
└── PresenceGuardApp/                  # Thin macOS executable target (@main)
    ├── PresenceGuardApp.swift         # SwiftUI MenuBarExtra + Settings Window scene
    ├── AppDelegate.swift              # NSApplicationDelegate (.accessory policy)
    └── AppLifecycle.swift             # Production dependency assembly & startup/shutdown
```

---

## 3. State Machine Flow

```mermaid
stateDiagram-v2
    [*] --> paused: App Launch (if auto-start off)
    [*] --> initializing: App Launch (auto-start on)

    paused --> initializing: Start / Resume / Pause Timer Expired
    initializing --> present: Face Detected (confirmed)
    initializing --> possiblyAway: Startup Grace Elapsed (no face)
    initializing --> error: Camera Permission / Init Error

    present --> possiblyAway: Sustained Absence (debounce passed & HID grace expired/off)
    possiblyAway --> present: Face Confirmed (hysteresis met)
    possiblyAway --> away: Countdown Reaches 0
    away --> locking: Trigger Native Screen Lock (once)
    locking --> locked: Lock Verified / Session Locked
    locking --> error: Lock Command Failed (no retry loop)

    locked --> initializing: Session Unlocked (auto-resume on)
    locked --> paused: Session Unlocked (auto-resume off or paused)

    present --> paused: Pause / Stop / System Sleep
    possiblyAway --> paused: Pause / Stop / System Sleep
    present --> error: Camera Disconnected / Occupied / Vision Failure
    possiblyAway --> error: Camera Disconnected / Occupied / Vision Failure
    error --> initializing: Camera Reconnected / Interruption Ended
```

---

## 4. Threading & Memory Architecture

| Queue / Actor | Responsibilities | Why Isolated |
|---|---|---|
| `@MainActor` | SwiftUI Menu Bar & Settings, `PresenceCoordinator`, `AbsenceTimer`, `SettingsStore` | Instant UI updates; zero camera/Vision blocking on main thread |
| `com.presenceguard.camera.session` (Serial, `.userInitiated`) | `AVCaptureSession` setup, `startRunning()`, `stopRunning()`, teardown | Prevents AVFoundation deadlocks and main-thread stalls |
| `com.presenceguard.camera.output` (Serial, `.utility`) | `AVCaptureVideoDataOutputSampleBufferDelegate` monotonic throttle + `VisionProcessor.analyze` | Zero-copy `CVPixelBuffer` consumption; `alwaysDiscardsLateVideoFrames = true` prevents queue buildup |
| `com.presenceguard.vision.worker` (Serial, `.utility`) | Async standalone Vision evaluation (`evaluateOffMainThread`) | Used for isolated/test evaluation without blocking callers |

### Key Architecture Decisions

- **Why keep `AVCaptureSession` running with monotonic frame dropping instead of opening/closing the camera every 2 seconds?**
  Opening and closing a macOS webcam repeatedly induces heavy ISP warm-up CPU spikes, auto-exposure/auto-white-balance lag (harming face detection accuracy), and distracting camera LED blinking. Keeping a `640×480` YUV session at the lowest supported hardware FPS while immediately dropping intermediate frames in nanoseconds before touching pixels achieves **< 0.25% Vision CPU** while completely releasing hardware on pause, lock, sleep, or display sleep.
- **Why `SACLockScreenImmediate` with `/usr/bin/pmset displaysleepnow` fallback?**
  macOS does not expose a public Swift API that immediately invokes Lock Screen independently of System Settings → Lock Screen's password grace delay. `SACLockScreenImmediate` (resolved dynamically via `dlopen`/`dlsym` from `login.framework`) matches Apple's native Control+Command+Q lock action without simulating keystrokes or logging out. If unavailable or if the user selects strictly public commands, `ScreenLockManager` cleanly uses `/usr/bin/pmset displaysleepnow`.
- **Why IOKit `HIDIdleTime` instead of `CGEventTap`?**
  `CGEventTap` requires intrusive Accessibility or Input Monitoring permissions and intercepts actual user events. Querying `IOHIDSystem`'s `HIDIdleTime` property is read-only, returns only nanoseconds elapsed since last input, requires **zero** extra macOS permissions, and never observes keystrokes or cursor coordinates.
