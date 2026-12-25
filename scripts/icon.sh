#!/usr/bin/env bash
# Draws the icon again from the app's own art and packs it into Resources/Magnetar.icns.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --product Magnetar
work="$(mktemp -d)"
.build/debug/Magnetar --icon "$work/Magnetar.iconset"
iconutil -c icns "$work/Magnetar.iconset" -o Resources/Magnetar.icns
echo "Resources/Magnetar.icns, drawn in $work"
