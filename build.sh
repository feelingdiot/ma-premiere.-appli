#!/bin/bash
# Compile SonCapture et crée build/SonCapture.app
# Utilisation :  ./build.sh           -> crée l'app dans build/
#                ./build.sh install   -> la copie aussi dans /Applications
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="build/SonCapture.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/SonCapture" "$APP/Contents/MacOS/SonCapture"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"

if [ "${1:-}" = "install" ]; then
    rm -rf "/Applications/SonCapture.app"
    cp -R "$APP" /Applications/
    echo "✅ Installée dans /Applications/SonCapture.app"
    open "/Applications/SonCapture.app"
else
    echo "✅ App créée : $APP"
    open "$APP"
fi
