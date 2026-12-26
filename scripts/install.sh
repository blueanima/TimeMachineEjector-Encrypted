#!/usr/bin/env bash

set -euo pipefail

GREEN='\033[0;32m'
BLUE='\033[0;34m'
RED='\033[0;31m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/.."

usage() {
    cat <<EOF
用法: ./scripts/install.sh [OPTIONS]

构建 Release 版本，替换 /Applications/TimeMachineEjector Encrypted.app 并启动。

参数:
  --no-launch  安装后不启动应用
  -h, --help   显示本帮助

示例:
  ./scripts/install.sh                 # 构建、安装并启动
  ./scripts/install.sh --no-launch     # 仅构建并安装，不启动

依赖:
  - macOS 13 及以上、Xcode 命令行工具（xcodebuild / ditto / osascript）
  - 有效的 Apple Development 签名证书（对应项目 DEVELOPMENT_TEAM）
EOF
}

LAUNCH=true

while [[ $# -gt 0 ]]; do
    case $1 in
        -h|--help)
            usage
            exit 0
            ;;
        --no-launch)
            LAUNCH=false
            shift
            ;;
        *)
            echo -e "${RED}未知选项: $1${NC}" >&2
            usage >&2
            exit 1
            ;;
    esac
done

BUNDLE_ID="com.blueanima.TimeMachineEjectorEncrypted"
DERIVED_DATA="build/release"
BUILT_APP="$DERIVED_DATA/Build/Products/Release/TimeMachineEjector Encrypted.app"
INSTALLED_APP="/Applications/TimeMachineEjector Encrypted.app"
# 仅结束从安装位置启动的进程，避免误杀 Xcode 的 Debug 构建
INSTALLED_BINARY="$INSTALLED_APP/Contents/MacOS/TimeMachineEjector Encrypted"

step() {
    echo -e "${BLUE}==> $1${NC}"
}

step "构建 Release 版本"
xcodebuild build \
    -project TimeMachineEjector.xcodeproj \
    -scheme TimeMachineEjector \
    -configuration Release \
    -derivedDataPath "$DERIVED_DATA" \
    -quiet

if pgrep -xf "$INSTALLED_BINARY" >/dev/null; then
    step "结束正在运行的 TimeMachineEjector Encrypted"
    osascript -e "tell application id \"$BUNDLE_ID\" to quit"
    for _ in {1..20}; do
        pgrep -xf "$INSTALLED_BINARY" >/dev/null || break
        sleep 0.5
    done
    if pgrep -xf "$INSTALLED_BINARY" >/dev/null; then
        echo -e "${RED}TimeMachineEjector Encrypted 未在 10 秒内退出${NC}" >&2
        exit 1
    fi
fi

step "替换 $INSTALLED_APP"
rm -rf "$INSTALLED_APP"
ditto "$BUILT_APP" "$INSTALLED_APP"

if [[ "$LAUNCH" == true ]]; then
    step "启动应用"
    open "$INSTALLED_APP"
fi

echo -e "${GREEN}安装完成: $INSTALLED_APP${NC}"
