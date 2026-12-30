# Security & Privacy Policy

## Reporting a Vulnerability

If you discover a security vulnerability or privacy regression in **KakapoAirLock** (for example, unintended frame retention, screen-lock safeguard bypass, privilege escalation, or permission handling flaws), please **do not** open a public issue with exploit details.

Instead:
1. Use GitHub's **Private Vulnerability Reporting** ("Report a vulnerability") on the [KakapoAirLock repository](https://github.com/RITHYHONG/KakapoAirLock/security), or
2. Contact the maintainer privately through GitHub with steps to reproduce and affected macOS version.

We aim to acknowledge reports promptly and verify fixes with regression tests before public disclosure.

---

## Security & Privacy Design Invariants

KakapoAirLock enforces the following guarantees by architecture (detailed in [docs/PRIVACY_AND_SECURITY.md](docs/PRIVACY_AND_SECURITY.md)):

- **Zero Network Footprint**: No outbound or inbound network code exists.
- **Zero Frame Retention**: `CVPixelBuffer` frames are consumed synchronously inside an `autoreleasepool` on a background queue and never copied to disk or IPC.
- **Non-Destructive Screen Lock Only**: Lock execution never logs out the user, shuts down macOS, restarts the machine, or executes shell-interpolated commands.
- **Protected Lock Safeguards**: Already-locked pre-checks, single-flight locking, and cooldown windows prevent runaway lock loops.
- **Validated Configuration**: Persisted preferences are strictly range-clamped on load.
