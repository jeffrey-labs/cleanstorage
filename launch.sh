#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${ROOT}"

usage() {
  cat <<'EOF'
用法:
  ./launch.sh              构建并打开 SwiftUI 图形界面（默认）
  ./launch.sh app          同上
  ./launch.sh dev          构建后直接运行可执行文件（不打包 .app，便于调试）
  ./launch.sh build        仅构建图形界面，不启动
  ./launch.sh scan <path>  构建后命令行扫描
  ./launch.sh trash <path> 构建后命令行移废纸篓预览
  ./launch.sh test         运行测试
  ./launch.sh -h|--help    显示本帮助

依赖: macOS 14+，已安装 Xcode 或 Swift 6 工具链（命令行可用 swift）。
EOF
}

require_swift() {
  if ! command -v swift >/dev/null 2>&1; then
    echo "未找到 swift。请安装 Xcode 或 Swift 工具链。" >&2
    exit 1
  fi
}

launch_app_bundle() {
  echo "正在构建图形界面..."
  APP_DIR="$("${ROOT}/Scripts/make-app.sh")"
  echo "正在打开: ${APP_DIR}"
  open "${APP_DIR}"
}

launch_dev_binary() {
  echo "正在构建 CleanStorageApp..."
  swift build --product CleanStorageApp
  local bin="${ROOT}/.build/debug/CleanStorageApp"
  echo "正在启动: ${bin}"
  exec "${bin}"
}

main() {
  require_swift

  local cmd="${1:-app}"
  case "${cmd}" in
    -h|--help|help)
      usage
      ;;
    app|"")
      launch_app_bundle
      ;;
    dev)
      launch_dev_binary
      ;;
    build)
      "${ROOT}/Scripts/make-app.sh" >/dev/null
      echo "已构建: ${ROOT}/.build/CleanStorage.app"
      ;;
    scan|trash|test)
      exec "${ROOT}/start.sh" "${cmd}" "${@:2}"
      ;;
    *)
      echo "未知子命令: ${cmd}" >&2
      echo >&2
      usage >&2
      exit 1
      ;;
  esac
}

main "$@"