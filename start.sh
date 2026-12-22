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

ORIGINAL_PWD="$(pwd)"
PACKAGE_DIR="$(resolve_package_dir)"
cd "${PACKAGE_DIR}"

absolutize() {
  local value="$1"
  if [[ "${value}" == /* ]]; then
    printf '%s\n' "${value}"
  else
    printf '%s\n' "${ORIGINAL_PWD}/${value}"
  fi
}

echo "项目目录: ${PACKAGE_DIR}"

if [[ $# -eq 0 ]]; then
  echo "正在构建（Release）..."
  swift build -c release
  echo
  usage
  exit 0
fi

case "$1" in
  -h|--help|help)
    usage
    ;;
  build)
    echo "正在构建（Release）..."
    swift build -c release
    ;;
  test)
    echo "正在运行测试..."
    swift test
    ;;
  app)
    echo "正在构建图形界面（Release）..."
    APP_DIR="$("${PACKAGE_DIR}/Scripts/make-app.sh")"
    echo "正在启动: ${APP_DIR}"
    exec open "${APP_DIR}"
    ;;
  scan|trash)
    echo "正在构建（Release）..."
    swift build -c release --product cleanstorage
    command="$1"
    shift
    args=("${command}")
    if [[ $# -gt 0 ]]; then
      args+=("$(absolutize "$1")")
      shift
      args+=("$@")
    fi
    echo "正在启动: cleanstorage ${args[*]}"
    exec "${PACKAGE_DIR}/.build/release/cleanstorage" "${args[@]}"
    ;;
  *)
    echo "正在构建（Release）..."
    swift build -c release --product cleanstorage
    echo "正在启动: cleanstorage $*"
    exec "${PACKAGE_DIR}/.build/release/cleanstorage" "$@"
    ;;
esac
