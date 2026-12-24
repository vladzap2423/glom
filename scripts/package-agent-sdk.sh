#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
releases="$root/releases"
base="$releases/PingVela-SDK-Windows-Android-Agent.zip"
destination="$releases/PingVela-SDK-Windows-Android-macOS-Agent.zip"
macos="$releases/PingVelaMacSDK"
windows="$releases/WinDirect"

for input in "$base" "$macos/Package.swift" "$macos/PingVelaMobile.xcframework/Info.plist" \
  "$windows/PingVela.Direct.dll" "$windows/pingvela-direct.exe"; do
  if [[ ! -f "$input" ]]; then
    echo "Missing required archive input: $input" >&2
    exit 1
  fi
done

work="$(mktemp -d "$releases/.agent-sdk.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir "$work/staging"
unzip -q "$base" -d "$work/staging"
cp "$releases/AndroidDirect/pingvela-mobile-lab.aar" "$work/staging/Android/"
cp "$root/scripts/agent-kit-AGENTS.md" "$work/staging/AGENTS.md"
mkdir -p "$work/staging/macOS" "$work/staging/Windows/Direct"
cp -R -P "$macos" "$work/staging/macOS/"
for file in PingVela.Direct.dll PingVela.Direct.deps.json PingVela.Direct.pdb pingvela-direct.exe; do
  cp "$windows/$file" "$work/staging/Windows/Direct/"
done
cp "$root/mobile/NOTICES.txt" "$work/staging/Windows/Direct/NOTICES.txt"

# Keep the framework's versioned symlinks and ignore local SwiftPM build output.
(cd "$work/staging" && COPYFILE_DISABLE=1 zip -q -X -9 -y -r "$work/kit.zip" AGENTS.md Android Windows macOS \
  -x '*/.build/*' '*/.swiftpm/*' '*/.DS_Store' '*/._*')
unzip -tq "$work/kit.zip"
mv "$work/kit.zip" "$destination"
echo "$destination"
