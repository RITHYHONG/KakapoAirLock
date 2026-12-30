# Release, Code Signing & Notarization Guide

## 1. Local Development Release Build (Ad-Hoc Signed)

```bash
# Builds optimized arm64 PresenceGuard.app with AppIcon.icns and ad-hoc signature
./scripts/build-app.sh release

# Builds release .app + dist/PresenceGuard-1.0.0-arm64.zip + dist/PresenceGuard-1.0.0-arm64.dmg
./scripts/package-release.sh
```

Verify the signature and entitlements locally:
```bash
codesign --verify --deep --strict --verbose=2 build/PresenceGuard.app
codesign -d --entitlements - build/PresenceGuard.app
```

---

## 2. Production Signing & Apple Notarization (Direct Distribution)

To distribute PresenceGuard to end users without Gatekeeper warnings on macOS 14+, you need an **Apple Developer Program** account with a **Developer ID Application** certificate installed in your login keychain.

### Step 1: Identify Your Developer ID Certificate
```bash
security find-identity -v -p codesigning
```
Look for an entry such as:
`"Developer ID Application: Your Name (TEAMID1234)"`

### Step 2: Store Notarytool Credentials in Keychain (One-Time Setup)
```bash
xcrun notarytool store-credentials "PresenceGuardNotary" \
    --apple-id "you@example.com" \
    --team-id "TEAMID1234" \
    --password "xxxx-xxxx-xxxx-xxxx"
```
*(Use an App-Specific Password generated at appleid.apple.com.)*

### Step 3: Build, Hardened-Runtime Sign, Package, Notarize & Staple
```bash
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID1234)" \
NOTARYTOOL_PROFILE="PresenceGuardNotary" \
./scripts/package-release.sh
```

What `package-release.sh` executes automatically:
1. Builds `PresenceGuard` in `release` mode (`arm64`) and generates `AppIcon.icns`.
2. Signs `build/PresenceGuard.app` with `--options runtime --timestamp` and `Resources/PresenceGuard.entitlements`.
3. Verifies signature strictly (`codesign --verify --deep --strict`).
4. Creates `dist/PresenceGuard-<version>-arm64.zip` and `dist/PresenceGuard-<version>-arm64.dmg`.
5. Signs the `.dmg` with your Developer ID identity.
6. Submits the `.dmg` to Apple Notary Service (`xcrun notarytool submit --wait`).
7. Staples and validates the notarization ticket (`xcrun stapler staple` + `xcrun stapler validate`).

### Step 4: Final Gatekeeper Verification
```bash
spctl --assess --type execute --verbose build/PresenceGuard.app
xcrun stapler validate dist/PresenceGuard-1.0.0-arm64.dmg
```

---

## 3. Universal Binary Note (Optional Intel + Apple Silicon)

PresenceGuard targets Apple Silicon (`arm64`) primarily. If Intel Mac support is desired in the future, compile both architectures (`--arch arm64 --arch x86_64`) via `swift build -c release --arch arm64 --arch x86_64` inside `scripts/build-app.sh`.
