#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$PWD/../releases"
[ -f "$out/GlomMacSDK/Telegram/libtdjson.dylib" ] && grep -q GlomTelegram "$out/GlomMacSDK/Package.swift" || ../mobile/build-macos.sh
swift build -c release
bin="$(swift build -c release --show-bin-path)"
work="$(mktemp -d "$out/.app.XXXXXX")"
trap 'rm -rf "$work"' EXIT
app="$work/Glom.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp "$bin/GlomMac" "$app/Contents/MacOS/Glom"
cp "$bin/GlomMCP" "$app/Contents/MacOS/GlomMCP"
cp Info.plist "$app/Contents/"
cp Resources/{Coast.png,Glom.icns,GlomMark.png} ../mobile/NOTICES.txt "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
identity="$(security find-identity -v -p codesigning | awk '/Apple Development/ && !seen++ {print $2}')"
mkdir -p "$app/Contents/Frameworks"
cp "$out/GlomMacSDK/Telegram/"*.dylib "$app/Contents/Frameworks/"
cp "$out/GlomMacSDK/Telegram/"*-LICENSE.txt "$app/Contents/Resources/"
for lib in "$app/Contents/Frameworks/"*.dylib; do
  codesign --force --timestamp=none --sign "${PV_IDENTITY:-${identity:--}}" "$lib"
done
codesign --force --timestamp=none --sign "${PV_IDENTITY:-${identity:--}}" "$app/Contents/MacOS/GlomMCP"
codesign --force --timestamp=none --sign "${PV_IDENTITY:-${identity:--}}" "$app"
codesign --verify --strict --deep "$app"
ditto -c -k --keepParent --norsrc "$app" "$work/Glom-Mac.zip"
ditto "$app" "$out/Glom.app"
mv "$work/Glom-Mac.zip" "$out/"
