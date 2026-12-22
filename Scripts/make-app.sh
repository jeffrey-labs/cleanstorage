#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

# Progress must not go to stdout — launch.sh captures stdout as the .app path.
swift build -c release --product CleanStorageApp >&2

APP_DIR="${ROOT}/.build/CleanStorage.app"
MACOS_DIR="${APP_DIR}/Contents/MacOS"
RESOURCES_DIR="${APP_DIR}/Contents/Resources"
rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"
cp "${ROOT}/Packaging/Info.plist" "${APP_DIR}/Contents/Info.plist"
cp "${ROOT}/.build/release/CleanStorageApp" "${MACOS_DIR}/CleanStorageApp"
if [[ -f "${ROOT}/Packaging/AppIcon.icns" ]]; then
  cp "${ROOT}/Packaging/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi
chmod +x "${MACOS_DIR}/CleanStorageApp"
touch "${APP_DIR}"

printf '%s\n' "${APP_DIR}"
