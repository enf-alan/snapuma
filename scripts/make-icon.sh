#!/bin/bash
# Draws Resources/AppIcon.icns and docs/icon.png from the shapes in Sources/Snapuma/Paw.swift.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/icon.iconset"
swiftc -parse-as-library -o "$tmp/make" Sources/Snapuma/Paw.swift scripts/make-icon.swift
"$tmp/make" "$tmp/icon.iconset" ${1:+"$1"}
iconutil -c icns "$tmp/icon.iconset" -o Resources/AppIcon.icns
cp "$tmp/icon.iconset/icon_256x256.png" docs/icon.png
