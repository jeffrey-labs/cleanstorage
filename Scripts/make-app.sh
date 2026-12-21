#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

swift build --product CleanStorageApp

APP_DIR="${ROOT}/.build/CleanStorage.app"
MACOS_DIR="${APP_DIR}/Contents/MacOS"
rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}"
cp "${ROOT}/Packaging/Info.plist" "${APP_DIR}/Contents/Info.plist"
cp "${ROOT}/.build/debug/CleanStorageApp" "${MACOS_DIR}/CleanStorageApp"
chmod +x "${MACOS_DIR}/CleanStorageApp"

printf '%s\n' "${APP_DIR}"
