#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SDK_PATH="$(xcrun -sdk macosx --show-sdk-path)"
MODULE_CACHE="${ROOT_DIR}/.build/module-cache"
mkdir -p "${MODULE_CACHE}" "${ROOT_DIR}/.build/swiftpm-cache" "${ROOT_DIR}/.build/swiftpm-config" "${ROOT_DIR}/.build/swiftpm-security"

echo "==> Hardware & OS Profile"
sw_vers
echo "CPU: $(sysctl -n machdep.cpu.brand_string)"
echo "RAM: $(( $(sysctl -n hw.memsize) / 1024 / 1024 / 1024 )) GB"
echo "Arch: $(uname -m)"

echo ""
echo "==> Building Release App Bundle & Measuring Size"
"${ROOT_DIR}/scripts/build-app.sh" release
echo "Executable size: $(stat -f%z "${ROOT_DIR}/build/PresenceGuard.app/Contents/MacOS/PresenceGuard") bytes"

echo ""
echo "==> Running Performance & Vision Benchmark Suite"
CLANG_MODULE_CACHE_PATH="${MODULE_CACHE}" \
SWIFT_MODULECACHE_PATH="${MODULE_CACHE}" \
SDKROOT="${SDK_PATH}" \
swift test \
    --package-path "${ROOT_DIR}" \
    --disable-sandbox \
    --cache-path "${ROOT_DIR}/.build/swiftpm-cache" \
    --config-path "${ROOT_DIR}/.build/swiftpm-config" \
    --security-path "${ROOT_DIR}/.build/swiftpm-security" \
    -Xswiftc -module-cache-path -Xswiftc "${MODULE_CACHE}" \
    --filter "PresencePerformanceTests"
