#!/bin/bash
# Build a disposable app from the real macOS sources. Neither test hooks nor
# the TDJSON test double are included in PingVela.app distributed to users.
set -euo pipefail
cd "$(dirname "$0")/../.."
sdk="$(cd "${1:-releases/PingVelaMacSDK}" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/"{mobile,releases,macapp,fixtures}
rsync -a --exclude=.build --exclude=.swiftpm macapp/ "$work/macapp/"
cp mobile/NOTICES.txt "$work/mobile/"
ditto "$sdk" "$work/releases/PingVelaMacSDK"
cp scripts/direct-smoke/MacRestart.swift "$work/macapp/Sources/"
plutil -replace CFBundleIdentifier -string io.pingvela.restart-test "$work/macapp/Info.plist"
python3 - "$work/macapp/Sources" <<'PY'
from pathlib import Path
import sys
folder=Path(sys.argv[1])
p=folder/'App.swift'
s=p.read_text()
entry='if CommandLine.arguments.contains("--pingvela-history-check") { historyCheck(hub); return }'
assert s.count(entry)==1
p.write_text(s.replace(entry,'if Bundle.main.bundleIdentifier == "io.pingvela.restart-test" { if delegate.hub == nil { delegate.hub = hub; macRestartProbe() }; return }'))
p=folder/'Session.swift'
s=p.read_text()
start=s.index('  static let root =')
end=s.index('  static let index =',start)
p.write_text(s[:start]+'  static let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PV_MAC_PROBE"]!).appendingPathComponent("profiles")\n'+s[end:])
PY
PV_IDENTITY=- bash "$work/macapp/build.sh"
app="$work/releases/PingVela.app"
xcrun clang -dynamiclib -fobjc-arc -framework Foundation scripts/direct-smoke/fixture.m \
  -o "$app/Contents/Frameworks/isolated.dylib"
codesign --force -s - "$app/Contents/Frameworks/isolated.dylib"
codesign --force -s - "$app"
codesign --verify --deep --strict "$app"
python3 scripts/direct-smoke/mac-restart.py "$app/Contents/MacOS/PingVela" "$work/fixtures"
