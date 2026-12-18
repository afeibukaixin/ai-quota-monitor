#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="CodexQuotaMonitor"
if [[ $# == 0 ]]; then
    cd "$ROOT_DIR"
    APP_DIR="$ROOT_DIR/dist/$APP_NAME.app"
    universal=false
elif [[ $# == 3 && $1 == --universal && $3 == /*.app ]]; then
    # 补发历史版本时，Swift 源码、资源和 Info.plist 全部取自目标标签。
    cd "$2"
    APP_DIR="$3"
    universal=true
else
    echo "用法：$0 [--universal 源码目录 应用绝对路径.app]" >&2
    exit 2
fi

CONTENTS="$APP_DIR/Contents"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources/Brand"
executables=("$APP_NAME" QuotaStatusLine)
if "$universal"; then
    for arch in arm64 x86_64; do
        opts=(--configuration release --arch "$arch" --scratch-path ".build/release-$arch")
        swift build "${opts[@]}"
        bin="$(swift build "${opts[@]}" --show-bin-path)"
        if [[ $arch == arm64 ]]; then arm="$bin"; else intel="$bin"; fi
    done
    for name in "${executables[@]}"; do
        xcrun lipo -create "$arm/$name" "$intel/$name" -output "$CONTENTS/MacOS/$name"
        chmod 755 "$CONTENTS/MacOS/$name"
    done
else
    swift build --configuration release
    bin="$(swift build --configuration release --show-bin-path)"
    for name in "${executables[@]}"; do
        install -m 755 "$bin/$name" "$CONTENTS/MacOS/$name"
    done
fi

install -m 644 Resources/Info.plist "$CONTENTS/Info.plist"
install -m 644 Resources/Brand/* "$CONTENTS/Resources/Brand/"
install -m 644 LICENSE "$CONTENTS/Resources/LICENSE.txt"
if "$universal"; then
    install -m 644 "$ROOT_DIR/scripts/dmg/Monitor.icns" "$CONTENTS/Resources/Monitor.icns"
    plutil -replace CFBundleIconFile -string Monitor.icns "$CONTENTS/Info.plist"
fi

codesign --force --sign - "$CONTENTS/MacOS/QuotaStatusLine"
codesign --force --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
printf '应用已生成于 %s\n' "$APP_DIR"
