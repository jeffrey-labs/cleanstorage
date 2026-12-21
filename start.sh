#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  cat <<'EOF'
用法:
  ./start.sh                  构建项目并显示命令说明
  ./start.sh scan <path>      构建后扫描指定路径
  ./start.sh scan <path> --json
  ./start.sh trash <path>     预览重复文件，确认后移到废纸篓
  ./start.sh app              打开 SwiftUI 图形界面
  ./start.sh test             构建并运行测试
  ./start.sh build            仅构建
EOF
}

resolve_package_dir() {
  if [[ -f "${SCRIPT_DIR}/Package.swift" ]]; then
    printf '%s\n' "${SCRIPT_DIR}"
    return 0
  fi

  local candidate="${SCRIPT_DIR}/.worktrees/scan-duplicate-engine"
  if [[ -f "${candidate}/Package.swift" ]]; then
    printf '%s\n' "${candidate}"
    return 0
  fi

  echo "找不到 Package.swift。请在项目根目录运行 ./start.sh。" >&2
  return 1
}

if ! command -v swift >/dev/null 2>&1; then
  echo "未找到 swift。请先安装 Xcode 或 Swift 6 工具链。" >&2
  exit 1
fi

PACKAGE_DIR="$(resolve_package_dir)"
cd "${PACKAGE_DIR}"

echo "项目目录: ${PACKAGE_DIR}"

if [[ $# -eq 0 ]]; then
  echo "正在构建..."
  swift build
  echo
  usage
  exit 0
fi

case "$1" in
  -h|--help|help)
    usage
    ;;
  build)
    echo "正在构建..."
    swift build
    ;;
  test)
    echo "正在运行测试..."
    swift test
    ;;
  app)
    echo "正在构建图形界面..."
    APP_DIR="$("${PACKAGE_DIR}/Scripts/make-app.sh")"
    echo "正在启动: ${APP_DIR}"
    exec open "${APP_DIR}"
    ;;
  *)
    echo "正在构建..."
    swift build
    echo "正在启动: cleanstorage $*"
    exec swift run cleanstorage "$@"
    ;;
esac
