#!/bin/bash
# Compile SonCapture et crée build/SonCapture.app
# Utilisation :  ./build.sh           -> crée l'app dans build/
#                ./build.sh install   -> la copie aussi dans /Applications
set -euo pipefail
cd "$(dirname "$0")"

BUNDLE_ID="com.feelingdiot.SonCapture"

swift build -c release

APP="build/SonCapture.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/SonCapture" "$APP/Contents/MacOS/SonCapture"
cp Info.plist "$APP/Contents/Info.plist"

# Signature : macOS lie l'autorisation « Enregistrement de l'écran et de l'audio »
# à la signature de l'app. Avec un certificat stable, l'autorisation survit aux mises à jour.
# Ordre de préférence : certificat « SonCapture Dev » (voir README), « Apple Development », sinon signature jetable.
IDENTITY=""
if security find-identity -p codesigning 2>/dev/null | grep -q '"SonCapture Dev"'; then
    IDENTITY="SonCapture Dev"
else
    IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | grep '"Apple Development' | head -1 | awk '{print $2}' || true)
fi

if [ -n "$IDENTITY" ]; then
    codesign --force --deep --sign "$IDENTITY" "$APP"
    STABLE=1
    echo "🔏 Signée avec : $IDENTITY (l'autorisation sera conservée entre les mises à jour)"
else
    codesign --force --deep --sign - "$APP"
    STABLE=0
    echo "⚠️  Signature jetable : macOS redemandera l'autorisation après chaque mise à jour."
    echo "    Pour éviter ça, crée le certificat « SonCapture Dev » (voir README)."
fi

if [ "${1:-}" = "install" ]; then
    killall SonCapture 2>/dev/null || true
    rm -rf "/Applications/SonCapture.app"
    cp -R "$APP" /Applications/
    if [ "$STABLE" = "0" ]; then
        # L'ancienne autorisation ne correspond plus : on l'efface pour que macOS redemande proprement.
        tccutil reset ScreenCapture "$BUNDLE_ID" >/dev/null 2>&1 || true
        echo "🔐 Au premier enregistrement, accepte l'autorisation, puis quitte et relance SonCapture."
    fi
    echo "✅ Installée dans /Applications/SonCapture.app"
    open "/Applications/SonCapture.app"
else
    echo "✅ App créée : $APP"
    open "$APP"
fi
