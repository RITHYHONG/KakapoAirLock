#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="PresenceGuard"
SRC_BUNDLE="${ROOT_DIR}/build/${APP_NAME}.app"
DEST_DIR="${INSTALL_DIR:-/Applications}"
DEST_BUNDLE="${DEST_DIR}/${APP_NAME}.app"

if pgrep -x "${APP_NAME}" >/dev/null 2>&1; then
    echo "PresenceGuard is currently running."
    echo "Please quit PresenceGuard from the menu bar (⌘Q) first, then re-run 'make install'." >&2
    exit 1
fi

echo "==> Building signed release ${APP_NAME}.app..."
"${ROOT_DIR}/scripts/build-app.sh" release

if [[ ! -d "${SRC_BUNDLE}" ]]; then
    echo "Error: Built bundle not found at ${SRC_BUNDLE}" >&2
    exit 1
fi

echo "==> Verifying signature before installation..."
codesign --verify --deep --strict "${SRC_BUNDLE}"

if [[ ! -w "${DEST_DIR}" ]]; then
    echo "Error: Destination directory '${DEST_DIR}' is not writable by $(whoami)." >&2
    echo "Run with an explicit writable INSTALL_DIR (e.g., INSTALL_DIR=\$HOME/Applications make install) or copy manually." >&2
    exit 1
fi

echo "==> Installing to ${DEST_BUNDLE}..."
ditto "${SRC_BUNDLE}" "${DEST_BUNDLE}"
codesign --verify --deep --strict "${DEST_BUNDLE}"

echo ""
echo "==> Installed successfully: ${DEST_BUNDLE}"
echo ""
echo "Next steps for live M2 hardware verification:"
echo "  1. Launch: open \"${DEST_BUNDLE}\""
echo "  2. Grant macOS Camera permission when prompted."
echo "  3. Click the PresenceGuard menu bar icon -> Settings... (⌘,) -> Diagnostics."
echo "  4. Enable 'Dry-Run Lock Mode' to test FaceTime HD detection, lighting, HID idle,"
echo "     RAM footprint, and 30s countdown expiration without locking your Mac."
echo "  5. Disable 'Dry-Run Lock Mode' and click 'Test Screen Lock Now...' (or complete"
echo "     a real 30s countdown) to verify native Lock Screen and auto-resume on unlock."
