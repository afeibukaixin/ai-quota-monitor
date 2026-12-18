#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="CodexQuotaMonitor"
APP_DIR="$ROOT_DIR/dist/$APP_NAME.app"
CONTENTS="$APP_DIR/Contents"

swift build --configuration release
BIN_DIR="$(swift build --configuration release --show-bin-path)"

mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources/Brand"
install -m 755 "$BIN_DIR/$APP_NAME" "$CONTENTS/MacOS/$APP_NAME"
install -m 755 "$BIN_DIR/QuotaStatusLine" "$CONTENTS/MacOS/QuotaStatusLine"
install -m 644 "$ROOT_DIR/Resources/Info.plist" "$CONTENTS/Info.plist"
install -m 644 "$ROOT_DIR"/Resources/Brand/* "$CONTENTS/Resources/Brand/"
codesign --force --sign - "$CONTENTS/MacOS/QuotaStatusLine"
codesign --force --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
printf '应用已生成于 %s\n' "$APP_DIR"
