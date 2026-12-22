#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

# Progress must not go to stdout — launch.sh captures stdout as the .app path.
swift build -c release --product CleanStorageApp >&2

APP_DIR="${ROOT}/.build/CleanStorage.app"
MACOS_DIR="${APP_DIR}/Contents/MacOS"
rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}"
cp "${ROOT}/Packaging/Info.plist" "${APP_DIR}/Contents/Info.plist"
cp "${ROOT}/.build/release/CleanStorageApp" "${MACOS_DIR}/CleanStorageApp"
chmod +x "${MACOS_DIR}/CleanStorageApp"

printf '%s\n' "${APP_DIR}"
