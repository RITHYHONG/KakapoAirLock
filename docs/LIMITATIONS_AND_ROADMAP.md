# Known Limitations & Future Improvements

## 1. Current Known Limitations

1. **Direct Distribution vs. Mac App Store (MAS)**:
   - The default immediate lock strategy (`SACLockScreenImmediate` via `login.framework`) uses an undocumented Apple private framework symbol and is incompatible with Mac App Store review and App Sandbox.
   - Mitigation: PresenceGuard includes a strictly public fallback (`DisplaySleepLockExecutor` using `/usr/bin/pmset displaysleepnow`) and is structured cleanly for notarized direct distribution.
2. **Display-Sleep Password Grace Delay in `displaySleepOnly` Mode**:
   - When `displaySleepOnly` (`pmset displaysleepnow`) is selected, macOS turns off the display immediately, but actual password enforcement depends on the user's macOS setting under **System Settings → Lock Screen → Require password after screen saver begins or display is turned off** (must be set to **Immediately** for instant locking).
3. **Extreme Lighting, Occlusion & Side Profiles**:
   - Even with `VNDetectFaceRectanglesRequestRevision3` and low-light confidence adaptation, complete darkness, a covered webcam shutter, or extreme 90° side profiles prevent face detection.
   - Mitigation: Configurable absence debounce, optional bounded keyboard/mouse grace extension (`maxActivityOverrideSeconds`), and explicit low-light status indication.
4. **Clamshell Mode (Closed MacBook Lid with External Display)**:
   - Closing the MacBook lid makes the built-in FaceTime HD camera unavailable.
   - Mitigation: PresenceGuard fails safely without locking by default, supports selecting an external/Studio Display/Continuity webcam, and provides an opt-in **Fall back to keyboard/mouse inactivity** mode for clamshell setups.
5. **Single-User Presence vs. Bystander Distinction**:
   - By design (privacy-first, no facial recognition or biometric identity matching), PresenceGuard only detects whether *any* human face is present—not whether it is specifically the workstation owner.
6. **Hardware Validation Boundary in Automated CI**:
   - Automated tests verified Apple Vision inference on synthetic `640×480` YUV buffers, AVFoundation camera discovery (`FaceTime HD Camera`), IOKit `HIDIdleTime`, and `SACLockScreenImmediate` symbol resolution, but live TCC-granted camera streaming and actual desktop lock invocation require interactive user execution (see [TEST_RESULTS.md](TEST_RESULTS.md)).

---

## 2. Planned Future Improvements

- **Upper-Body / Human Presence Secondary Detector (`VNDetectHumanRectanglesRequest`)**: Optional toggle to detect a seated user even when looking far away from the webcam (e.g., dual-monitor setups or reading notes), while maintaining strictly non-biometric local processing.
- **Per-App Suppression Rules (Presentation & Video Call Awareness)**: Automatically pause locking while full-screen video playback, Keynote/PowerPoint presentations, or active conferencing sessions are detected.
- **Trusted Wi-Fi / Location Profiles**: Optionally relax absence timeout on a trusted home Wi-Fi network while enforcing strict 30-second auto-lock in public spaces (cafés, offices, travel).
- **Menu Bar Live Diagnostic Popover & Sparkline**: Optional collapsible energy/latency view in Settings for power users monitoring battery impact.
- **Universal Binary (`arm64` + `x86_64`) & Homebrew Cask Formula**: Automated GitHub Actions release workflow publishing notarized `.dmg` artifacts and SHA-256 checksums.
