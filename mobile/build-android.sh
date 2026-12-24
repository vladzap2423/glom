#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p releases "$work/aar" "$work/add"
(cd mobile && gomobile bind -target=android/arm64,android/amd64 -androidapi=26 -javapkg=io.pingvela -o "$work/mobile.aar" ./bridge)
unzip -q "$work/mobile.aar" -d "$work/aar"
javac --release 8 -encoding UTF-8 -cp "$ANDROID_HOME/platforms/android-35/android.jar:$work/aar/classes.jar" -d "$work/add" \
 android/mobile/MobileBackup.java android/src/main/java/io/pingvela/sdk/*.java android/local/src/io/pingvela/local/*.java \
 android/local/src/io/pingvela/storage/*.java android/secure/src/main/java/io/pingvela/secure/*.java
mkdir -p "$work/add/META-INF"
cp mobile/NOTICES.txt "$work/add/META-INF/PingVela-NOTICES.txt"
jar uf "$work/aar/classes.jar" -C "$work/add" .
cat android/mobile/consumer-rules.pro >> "$work/aar/proguard.txt"
(cd "$work/aar" && zip -q -r "$work/pingvela-mobile.aar" .)
mv "$work/pingvela-mobile.aar" "${PV_AAR_OUTPUT:-$root/releases/pingvela-mobile.aar}"
