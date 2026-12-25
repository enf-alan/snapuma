#!/bin/bash
# Builds dist/Snapuma.app. Without the certificate from setup-signing.sh it is signed ad hoc, which is fine for trying things out.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/signing-env.sh
version=$(cat VERSION); build=$(git rev-list --count HEAD 2>/dev/null || echo 1)
archs=(--arch arm64); [ "${UNIVERSAL:-0}" = 1 ] && archs+=(--arch x86_64)
swift build -c release --product Snapuma "${archs[@]}" >"${TMPDIR:-/tmp}/snapuma-build.log" 2>&1 || { grep -E 'error' "${TMPDIR:-/tmp}/snapuma-build.log" | cut -c1-300 | head; exit 1; }
bin=$(swift build -c release --product Snapuma "${archs[@]}" --show-bin-path)
app=dist/Snapuma.app
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp "$bin/Snapuma" "$app/Contents/MacOS/"
strip -x "$app/Contents/MacOS/Snapuma" 2>/dev/null || true
[ -f Resources/AppIcon.icns ] || swift scripts/make-icon.swift Resources/AppIcon.icns
cp Resources/AppIcon.icns LICENSE "$app/Contents/Resources/"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE"
sed "s/@VERSION@/$version/; s/@BUILD@/$build/" Resources/Info.plist > "$app/Contents/Info.plist"
fw="$app/Contents/Frameworks/Sparkle.framework"
ditto .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$fw"
# Those services are only for sandboxed apps.
rm -rf "$fw/XPCServices" "$fw/Versions/B/XPCServices" "$fw/Headers" "$fw/PrivateHeaders" "$fw/Modules" "$fw/Versions/B/Headers" "$fw/Versions/B/PrivateHeaders" "$fw/Versions/B/Modules"
sign=(codesign --force --timestamp=none)
if [ -f "$KEYCHAIN" ]; then
  security unlock-keychain -p "$(security find-generic-password -a "$USER" -s "$SECRET" -w)" "$KEYCHAIN"
  hash=$(security find-certificate -c "$IDENTITY" -Z "$KEYCHAIN" | awk '/SHA-1/ {print $3; exit}')
  sign+=(--keychain "$KEYCHAIN" --sign "$hash")
else echo "No certificate: signing ad hoc"; sign+=(--sign -); fi
for part in "$fw/Versions/B/Autoupdate" "$fw/Versions/B/Updater.app" "$fw" "$app"; do "${sign[@]}" "$part" 2>&1 | grep -v 'replacing existing' || true; done
codesign --verify --deep --strict "$app"
echo "Built $app $version ($build) $(lipo -archs "$app/Contents/MacOS/Snapuma")"
