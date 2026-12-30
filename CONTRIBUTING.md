# Contributing to KakapoAirLock

Thank you for your interest in contributing to **KakapoAirLock**!

## Core Engineering & Privacy Non-Negotiables

Every pull request must uphold these foundational principles:

1. **100% Local & Offline**: No network requests, analytics, telemetry, crash uploaders, or external AI APIs.
2. **Zero Media Persistence**: Never save, encode, cache, transmit, or log camera frames (`CMSampleBuffer` / `CVPixelBuffer`).
3. **Presence Only — Never Facial Recognition**: Never extract facial landmarks for identity matching, biometric embeddings, or user recognition.
4. **Native Apple Frameworks Only**: Do not introduce Electron, Python runtimes, or unnecessary third-party dependencies.
5. **Swift 6 Strict Concurrency**: Code must compile cleanly with zero concurrency warnings under Swift 6 language mode.
6. **Fail Safe**: Sensor errors, permission denials, or disconnections must never unexpectedly lock the user's Mac by default.

---

## Local Development Workflow

```bash
# 1. Build the Swift package
make build

# 2. Run fast unit and state-machine tests
make test-unit

# 3. Run the complete suite (includes Apple Vision integration & performance benchmarks)
make test

# 4. Assemble and verify the native .app bundle
make app
```

---

## Pull Request Checklist

- [ ] Code adheres to modular separation of concerns (`Core`, `Camera`, `Detection`, `Monitoring`, `System`, `Storage`, `UI`).
- [ ] All state machine changes include deterministic unit tests in `Tests/PresenceGuardStateMachineTests/`.
- [ ] Side effects (camera, lock execution, notifications, clock) remain dependency-injected behind protocols so automated tests never touch live desktop lock state.
- [ ] `make test` passes with zero warnings and zero failures.
- [ ] Relevant documentation in `docs/` and `README.md` is updated if behavior or settings changed.
