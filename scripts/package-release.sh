#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="PresenceGuard"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${ROOT_DIR}/Resources/Info.plist")"
DIST_DIR="${ROOT_DIR}/dist"
APP_BUNDLE="${ROOT_DIR}/build/${APP_NAME}.app"
ZIP_PATH="${DIST_DIR}/${APP_NAME}-${VERSION}-arm64.zip"
DMG_PATH="${DIST_DIR}/${APP_NAME}-${VERSION}-arm64.dmg"

echo "==> Building release ${APP_NAME}.app (v${VERSION})..."
"${ROOT_DIR}/scripts/build-app.sh" release

mkdir -p "${DIST_DIR}"
rm -f "${ZIP_PATH}" "${DMG_PATH}"

echo "==> Creating notarization archive: ${ZIP_PATH}"
ditto -c -k --keepParent "${APP_BUNDLE}" "${ZIP_PATH}"

if [[ "${SKIP_DMG:-0}" != "1" ]]; then
    echo "==> Creating distributable disk image: ${DMG_PATH}"
    STAGE_DIR="$(mktemp -d)"
    trap 'rm -rf "${STAGE_DIR}"' EXIT
    cp -R "${APP_BUNDLE}" "${STAGE_DIR}/${APP_NAME}.app"
    ln -s /Applications "${STAGE_DIR}/Applications"
    if hdiutil create \
        -volname "${APP_NAME} ${VERSION}" \
        -srcfolder "${STAGE_DIR}" \
        -ov -format UDZO \
        "${DMG_PATH}" >/dev/null 2>&1; then
        if [[ -n "${CODESIGN_IDENTITY:-}" && "${CODESIGN_IDENTITY}" != "-" ]]; then
            echo "==> Signing DMG with identity: ${CODESIGN_IDENTITY}"
            codesign --force --timestamp --sign "${CODESIGN_IDENTITY}" "${DMG_PATH}"
        fi
    else
        echo "Warning: hdiutil could not create DMG in this restricted environment; ZIP archive is ready."
        rm -f "${DMG_PATH}"
    fi
fi

echo "==> Release artifacts ready:"
ls -lh "${DIST_DIR}"

if [[ -n "${NOTARYTOOL_PROFILE:-}" ]]; then
    echo "==> Submitting to Apple Notary Service using profile '${NOTARYTOOL_PROFILE}'..."
    xcrun notarytool submit "${DMG_PATH}" --keychain-profile "${NOTARYTOOL_PROFILE}" --wait
    xcrun stapler staple "${DMG_PATH}"
    xcrun stapler validate "${DMG_PATH}"
    echo "==> Notarized and stapled successfully."
else
    echo "==> Skipping Apple notarization (set CODESIGN_IDENTITY and NOTARYTOOL_PROFILE to notarize)."
fi
