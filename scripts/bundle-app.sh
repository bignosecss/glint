#!/usr/bin/env bash
# Build a self-contained .app from the SwiftPM target and ad-hoc sign it.
# No Xcode project, no provisioning profile, no notarisation.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-release}"
APP="$ROOT/build/Glint.app"

swift build -c "$CONFIG" --package-path "$ROOT/mac"
BIN_DIR="$(swift build -c "$CONFIG" --package-path "$ROOT/mac" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Glint" "$APP/Contents/MacOS/Glint"
cp "$ROOT/mac/Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Prefer a stable self-signed identity: TCC keys Accessibility grants to the
# code signature, so rebuilding under an ad-hoc signature silently invalidates
# the user's grant every time. Fall back to ad-hoc if no identity exists.
IDENTITY="${GLINT_SIGN_IDENTITY:-Glint Dev}"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"${IDENTITY}\""; then
    codesign --force --sign "$IDENTITY" --identifier app.glint "$APP" >/dev/null 2>&1
    echo "signed with ${IDENTITY}"
else
    codesign --force --sign - --identifier app.glint "$APP" >/dev/null 2>&1
    echo "signed ad-hoc (see docs/RUNBOOK.md to create a stable identity)"
fi
codesign --verify --deep --strict "$APP"

echo "built $APP"
