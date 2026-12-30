#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIGURATION="${1:-release}"
APP_NAME="PresenceGuard"
BUILD_DIR="${ROOT_DIR}/build"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "==> Building ${APP_NAME} (${CONFIGURATION})..."
SDK_PATH="$(xcrun -sdk macosx --show-sdk-path)"
MODULE_CACHE="${ROOT_DIR}/.build/module-cache"
mkdir -p "${MODULE_CACHE}" "${ROOT_DIR}/.build/swiftpm-cache" "${ROOT_DIR}/.build/swiftpm-config" "${ROOT_DIR}/.build/swiftpm-security"

SWIFT_FLAGS=(
    --package-path "${ROOT_DIR}"
    -c "${CONFIGURATION}"
    --disable-sandbox
    --cache-path "${ROOT_DIR}/.build/swiftpm-cache"
    --config-path "${ROOT_DIR}/.build/swiftpm-config"
    --security-path "${ROOT_DIR}/.build/swiftpm-security"
    -Xswiftc -module-cache-path
    -Xswiftc "${MODULE_CACHE}"
)

CLANG_MODULE_CACHE_PATH="${MODULE_CACHE}" \
SWIFT_MODULECACHE_PATH="${MODULE_CACHE}" \
SDKROOT="${SDK_PATH}" \
swift build "${SWIFT_FLAGS[@]}" --product "${APP_NAME}"

BIN_PATH="$(CLANG_MODULE_CACHE_PATH="${MODULE_CACHE}" SWIFT_MODULECACHE_PATH="${MODULE_CACHE}" SDKROOT="${SDK_PATH}" swift build "${SWIFT_FLAGS[@]}" --show-bin-path)/${APP_NAME}"
if [[ ! -x "${BIN_PATH}" ]]; then
    echo "Error: Built executable not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
cp "${ROOT_DIR}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"
printf 'APPL????' > "${CONTENTS_DIR}/PkgInfo"

if [[ -x "${ROOT_DIR}/scripts/generate-icon.swift" ]]; then
    echo "==> Generating native macOS AppIcon.icns..."
    SDKROOT="${SDK_PATH}" CLANG_MODULE_CACHE_PATH="${MODULE_CACHE}" SWIFT_MODULECACHE_PATH="${MODULE_CACHE}" \
        swift "${ROOT_DIR}/scripts/generate-icon.swift" "${RESOURCES_DIR}/AppIcon.icns" || \
        echo "Warning: Could not generate AppIcon.icns in current environment; continuing without custom .icns."
fi

SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
echo "==> Code signing with identity: ${SIGN_IDENTITY}"
if [[ "${SIGN_IDENTITY}" == "-" ]]; then
    codesign --force --sign - \
        --entitlements "${ROOT_DIR}/Resources/PresenceGuard.entitlements" \
        "${APP_BUNDLE}"
else
    codesign --force --options runtime --timestamp \
        --sign "${SIGN_IDENTITY}" \
        --entitlements "${ROOT_DIR}/Resources/PresenceGuard.entitlements" \
        "${APP_BUNDLE}"
fi

codesign --verify --deep --strict "${APP_BUNDLE}"
echo "==> Built and verified: ${APP_BUNDLE}"
du -sh "${APP_BUNDLE}"
