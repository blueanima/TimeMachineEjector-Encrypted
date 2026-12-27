#!/usr/bin/env bash

set -euo pipefail

GREEN='\033[0;32m'
BLUE='\033[0;34m'
RED='\033[0;31m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/.."

APP_NAME="TimeMachineEjector Encrypted"
PROJECT="TimeMachineEjector.xcodeproj"
SCHEME="TimeMachineEjector"
CONFIGURATION="Release"
DERIVED_DATA="build/release"
DIST_DIR="dist"
APP="$DERIVED_DATA/Build/Products/$CONFIGURATION/$APP_NAME.app"
PLIST_BUDDY="/usr/libexec/PlistBuddy"

usage() {
    cat <<EOF
用法: ./scripts/package.sh [OPTIONS]

构建 Release 版本，在 dist/ 下产出可发布的 zip 与 dmg（dmg 内含 .app 与
指向 /Applications 的 Applications 软链，便于拖拽安装）。

参数:
  --skip-dmg   只产出 zip，不生成 dmg（跳过 hdiutil）
  -h, --help   显示本帮助

示例:
  ./scripts/package.sh              # 产出 zip + dmg
  ./scripts/package.sh --skip-dmg   # 只产出 zip

产物:
  dist/TimeMachineEjector-Encrypted-v<版本>.zip
  dist/TimeMachineEjector-Encrypted-v<版本>.dmg

校验:
  - codesign --verify --deep --strict 校验 .app（含 zip / dmg 内的副本）
  - PlistBuddy 读取 CFBundleShortVersionString，与 project.pbxproj 的
    MARKETING_VERSION 比对
  - 打印每个产物的路径、大小与 sha256

依赖:
  - macOS 13 及以上、Xcode 命令行工具（xcodebuild / ditto / hdiutil / shasum）
  - 有效的 Apple Development 签名证书（对应项目 DEVELOPMENT_TEAM）
EOF
}

SKIP_DMG=false

while [[ $# -gt 0 ]]; do
    case $1 in
        -h|--help)
            usage
            exit 0
            ;;
        --skip-dmg)
            SKIP_DMG=true
            shift
            ;;
        *)
            echo -e "${RED}未知选项: $1${NC}" >&2
            usage >&2
            exit 1
            ;;
    esac
done

step() {
    echo -e "${BLUE}==> $1${NC}"
}

info() {
    echo "    $1"
}

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tme-package.XXXXXX")"
MOUNT_POINT="$WORK_DIR/mnt"

cleanup() {
    if [[ -d "$MOUNT_POINT" ]]; then
        hdiutil detach "$MOUNT_POINT" -force >/dev/null 2>&1 || true
    fi
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

step "构建 $CONFIGURATION 版本"
xcodebuild build \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -derivedDataPath "$DERIVED_DATA" \
    -quiet

if [[ ! -d "$APP" ]]; then
    echo -e "${RED}未找到构建产物: $APP${NC}" >&2
    exit 1
fi

step "校验签名与版本"
if ! codesign --verify --deep --strict --verbose=2 "$APP" 2>"$WORK_DIR/codesign.log"; then
    cat "$WORK_DIR/codesign.log" >&2
    echo -e "${RED}codesign 校验失败: $APP${NC}" >&2
    exit 1
fi
info "codesign --verify --deep --strict 通过"

VERSION="$("$PLIST_BUDDY" -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
BUILD_NUMBER="$("$PLIST_BUDDY" -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")"
BUNDLE_ID="$("$PLIST_BUDDY" -c "Print :CFBundleIdentifier" "$APP/Contents/Info.plist")"
EXPECTED_VERSION="$(grep -m1 'MARKETING_VERSION' "$PROJECT/project.pbxproj" | sed 's/.*= *//; s/;.*//')"

if [[ "$VERSION" != "$EXPECTED_VERSION" ]]; then
    echo -e "${RED}版本不一致: 产物 ${VERSION}，工程 ${EXPECTED_VERSION}${NC}" >&2
    exit 1
fi

info "版本: $VERSION (build $BUILD_NUMBER)"
info "bundle id: $BUNDLE_ID"
codesign -dv --verbose=2 "$APP" 2>&1 | grep -E '^(Authority|TeamIdentifier|Identifier|Timestamp)=' | while read -r line; do
    info "$line"
done

ARTIFACT_BASE="$DIST_DIR/TimeMachineEjector-Encrypted-v$VERSION"
ZIP="$ARTIFACT_BASE.zip"
DMG="$ARTIFACT_BASE.dmg"

mkdir -p "$DIST_DIR"
rm -f "$ZIP" "$DMG"

step "生成 zip"
# ditto 保留签名、扩展属性与符号链接
ditto -c -k --keepParent "$APP" "$ZIP"
info "$ZIP"

if [[ "$SKIP_DMG" == false ]]; then
    step "生成 dmg"
    STAGING="$WORK_DIR/dmg"
    mkdir -p "$STAGING"
    ditto "$APP" "$STAGING/$APP_NAME.app"
    ln -s /Applications "$STAGING/Applications"
    hdiutil create \
        -volname "$APP_NAME" \
        -srcfolder "$STAGING" \
        -ov \
        -format UDZO \
        "$DMG" >/dev/null
    info "$DMG"
fi

step "复核产物内容"
# zip 内的 .app 仍需通过签名与版本校验
# 用 ditto 解包（Archive Utility 的同一路径），才能把 AppleDouble 还原为扩展属性；unzip 会留下 ._ 文件导致签名失效
mkdir -p "$WORK_DIR/unzipped"
ditto -x -k "$ZIP" "$WORK_DIR/unzipped"
ZIPPED_APP="$WORK_DIR/unzipped/$APP_NAME.app"
codesign --verify --deep --strict "$ZIPPED_APP"
ZIPPED_VERSION="$("$PLIST_BUDDY" -c "Print :CFBundleShortVersionString" "$ZIPPED_APP/Contents/Info.plist")"
if [[ "$ZIPPED_VERSION" != "$VERSION" ]]; then
    echo -e "${RED}zip 内版本不一致: $ZIPPED_VERSION != $VERSION${NC}" >&2
    exit 1
fi
info "zip 内 .app 签名通过，版本 $ZIPPED_VERSION"

if [[ "$SKIP_DMG" == false ]]; then
    mkdir -p "$MOUNT_POINT"
    hdiutil attach "$DMG" -nobrowse -readonly -mountpoint "$MOUNT_POINT" >/dev/null
    codesign --verify --deep --strict "$MOUNT_POINT/$APP_NAME.app"
    DMG_VERSION="$("$PLIST_BUDDY" -c "Print :CFBundleShortVersionString" "$MOUNT_POINT/$APP_NAME.app/Contents/Info.plist")"
    if [[ "$DMG_VERSION" != "$VERSION" ]]; then
        echo -e "${RED}dmg 内版本不一致: $DMG_VERSION != $VERSION${NC}" >&2
        exit 1
    fi
    if [[ "$(readlink "$MOUNT_POINT/Applications")" != "/Applications" ]]; then
        echo -e "${RED}dmg 内的 Applications 软链缺失或指向不正确${NC}" >&2
        exit 1
    fi
    hdiutil detach "$MOUNT_POINT" >/dev/null
    rmdir "$MOUNT_POINT" 2>/dev/null || true
    info "dmg 内 .app 签名通过，版本 ${DMG_VERSION}，Applications 软链正常"
fi

step "产物清单"
report_artifact() {
    local path="$1"
    local size sha256
    size="$(du -h "$path" | awk '{print $1}')"
    sha256="$(shasum -a 256 "$path" | awk '{print $1}')"
    info "$(cd "$(dirname "$path")" && pwd)/$(basename "$path")"
    info "  大小: $size"
    info "  sha256: $sha256"
}

report_artifact "$ZIP"
if [[ "$SKIP_DMG" == false ]]; then
    report_artifact "$DMG"
fi

echo -e "${GREEN}打包完成，产物位于 $DIST_DIR/${NC}"
