#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$PWD/../releases"
[ -f "$out/PingVelaMacSDK/Telegram/libtdjson.dylib" ] && grep -q PingVelaTelegram "$out/PingVelaMacSDK/Package.swift" || ../mobile/build-macos.sh
swift build -c release
bin="$(swift build -c release --show-bin-path)"
work="$(mktemp -d "$out/.app.XXXXXX")"
trap 'rm -rf "$work"' EXIT
app="$work/PingVela.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp "$bin/PingVelaMac" "$app/Contents/MacOS/PingVela"
cp "$bin/PingVelaMCP" "$app/Contents/MacOS/PingVelaMCP"
cp Info.plist "$app/Contents/"
cp Resources/{Coast.png,PingVela.icns} ../mobile/NOTICES.txt "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
identity="$(security find-identity -v -p codesigning | awk '/Apple Development/ && !seen++ {print $2}')"
mkdir -p "$app/Contents/Frameworks"
cp "$out/PingVelaMacSDK/Telegram/"*.dylib "$app/Contents/Frameworks/"
cp "$out/PingVelaMacSDK/Telegram/"*-LICENSE.txt "$app/Contents/Resources/"
for lib in "$app/Contents/Frameworks/"*.dylib; do
  codesign --force --timestamp=none --sign "${PV_IDENTITY:-${identity:--}}" "$lib"
done
codesign --force --timestamp=none --sign "${PV_IDENTITY:-${identity:--}}" "$app/Contents/MacOS/PingVelaMCP"
codesign --force --timestamp=none --sign "${PV_IDENTITY:-${identity:--}}" "$app"
codesign --verify --strict --deep "$app"
ditto -c -k --keepParent --norsrc "$app" "$work/PingVela-Mac.zip"
ditto "$app" "$out/PingVela.app"
mv "$work/PingVela-Mac.zip" "$out/"
