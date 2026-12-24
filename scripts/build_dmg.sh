#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tag="${1:-}"
if [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "用法：$0 v主版本.次版本.修订号 [源码目录]" >&2
    exit 2
fi
source_dir="$(cd "${2:-$root}" && pwd)"
version="$(plutil -extract CFBundleShortVersionString raw "$source_dir/Resources/Info.plist")"
if [[ "v$version" != "$tag" ]]; then
    echo "标签 $tag 与应用版本 $version 不匹配，停止打包。" >&2
    exit 1
fi

(cd "$source_dir" && env -u QUOTA_LIVE_TEST -u QWEN_LIVE_SITE swift test)

work="$(mktemp -d "${TMPDIR:-/tmp}/quota-dmg.XXXXXXXX")"
mount="$work/volume"
attached=false
detach() {
    for delay in 1 2 4 8; do
        if hdiutil detach "$mount"; then attached=false; return 0; fi
        sleep "$delay"
    done
    return 1
}
cleanup() {
    if "$attached" && ! detach; then
        echo "请检查未能卸载的打包卷 $mount" >&2
        return 1
    fi
    rm -rf -- "$work"
}
trap cleanup EXIT

name="AI 额度监控.app"
dmg="AI-Quota-Monitor-$tag.dmg"
"$root/scripts/build_app.sh" --universal "$source_dir" "$work/$name"

# Python 依赖仅用于生成 Finder 布局，不打包进应用。
python3 -m venv "$work/venv"
"$work/venv/bin/python" -m pip --disable-pip-version-check install --only-binary=:all: \
    --require-hashes -r "$root/scripts/dmg/requirements.txt"
mkdir -p "$mount" "$root/dist"
hdiutil create -size 48m -fs HFS+ -volname 'AI Quota Monitor' "$work/stage.dmg"
hdiutil attach "$work/stage.dmg" -mountpoint "$mount" -nobrowse -noautoopen
attached=true
ditto --noextattr --noqtn "$work/$name" "$mount/$name"
ln -s /Applications "$mount/Applications"
install -m 644 "$root/scripts/dmg/background.tiff" "$mount/.background.tiff"
"$work/venv/bin/python" "$root/scripts/dmg/layout.py" "$mount" "$name"
detach

hdiutil convert "$work/stage.dmg" -format UDZO -o "$work/$dmg"
hdiutil verify "$work/$dmg"
hdiutil attach "$work/$dmg" -nobrowse -noautoopen -readonly -mountpoint "$mount"
attached=true
"$root/scripts/dmg/verify.sh" "$mount" "$version" "$source_dir"
detach

(cd "$work" && shasum -a 256 "$dmg" > "$dmg.sha256")
mv "$work/$dmg" "$work/$dmg.sha256" "$root/dist/"
echo "已生成并验证 $root/dist/$dmg"
