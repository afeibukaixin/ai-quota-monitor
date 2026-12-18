#!/usr/bin/env bash
set -euo pipefail

volume="${1:?需要已挂载的安装盘}"
version="${2:?需要验证的版本号}"
source_dir="${3:?需要源码目录}"
app="$volume/AI 额度监控.app"
contents="$app/Contents"
test "$(readlink "$volume/Applications")" = /Applications
test -s "$volume/.background.tiff"
test -s "$volume/.DS_Store"
test -s "$contents/Resources/Monitor.icns"
cmp "$source_dir/LICENSE" "$contents/Resources/LICENSE.txt"
diff -qr "$source_dir/Resources/Brand" "$contents/Resources/Brand"
plist="$contents/Info.plist"
test "$(plutil -extract CFBundleIdentifier raw "$plist")" = com.xiaoafei.codex-quota-monitor
test "$(plutil -extract CFBundleShortVersionString raw "$plist")" = "$version"
test "$(plutil -extract LSMinimumSystemVersion raw "$plist")" = 14.0
for name in CodexQuotaMonitor QuotaStatusLine; do
    bin="$contents/MacOS/$name"
    test -x "$bin"
    codesign --verify --strict --all-architectures "$bin"
    for arch in arm64 x86_64; do
        xcrun lipo "$bin" -verify_arch "$arch"
        xcrun vtool -arch "$arch" -show-build "$bin" | grep -Eq 'minos 14\.0( |$)'
    done
    echo "$name 已通过签名检查，支持 $(xcrun lipo -archs "$bin")，最低 macOS 14"
done
codesign --verify --deep --strict --all-architectures "$app"
