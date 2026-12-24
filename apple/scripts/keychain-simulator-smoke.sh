#!/bin/sh
# Creates and deletes a dedicated iOS simulator. Requires full Xcode.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pingvela-keychain.XXXXXX")
device=
cleanup() {
  if [ -n "$device" ]; then
    xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
    xcrun simctl delete "$device" >/dev/null 2>&1 || true
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
runtime=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; r=[x for x in json.load(sys.stdin)["runtimes"] if x.get("isAvailable") and x["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.iOS-")]; print(max(r,key=lambda x:tuple(map(int,x["version"].split("."))))["identifier"])')
type=$(xcrun simctl list devicetypes -j | python3 -c 'import json,sys; d=[x for x in json.load(sys.stdin)["devicetypes"] if x["name"].startswith("iPhone")]; print(next((x["identifier"] for x in d if x["name"]=="iPhone 17 Pro"),d[0]["identifier"]))')
device=$(xcrun simctl create "PingVela Keychain Smoke" "$type" "$runtime")
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b >/dev/null
cat > "$tmp/main.swift" <<'SWIFT'
import Foundation

enum Failure: Error { case unexpected }
do {
    let store = try KeychainMasterKey(service: "io.pingvela.sim-smoke." + UUID().uuidString)
    let first = UUID(), second = UUID()
    defer { try? store.delete(first); try? store.delete(second) }
    guard try store.load(first) == nil else { throw Failure.unexpected }
    let a = try store.loadOrCreate(first)
    let b = try store.loadOrCreate(second)
    guard a.count == 32, b.count == 32, a != b,
          try store.load(first) == a, try store.loadOrCreate(second) == b else { throw Failure.unexpected }
    try store.delete(first)
    guard try store.load(first) == nil, try store.load(second) == b else { throw Failure.unexpected }
    try store.delete(second)
    print("PASS")
} catch {
    print("FAIL: \(error)")
    exit(1)
}
SWIFT
cat > "$tmp/entitlements.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>application-identifier</key><string>io.pingvela.sim-keysmoke</string>
<key>keychain-access-groups</key><array><string>io.pingvela.sim-keysmoke</string></array>
</dict></plist>
PLIST
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
arch=$(uname -m)
# Simulator entitlements are embedded in the Mach-O; device signing is never used.
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -target "$arch-apple-ios15.0-simulator" \
  "$root/Sources/PingVela/KeychainMasterKey.swift" "$tmp/main.swift" -o "$tmp/KeySmoke" -framework Security \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __entitlements -Xlinker "$tmp/entitlements.plist"
codesign --force --sign - "$tmp/KeySmoke"
xcrun simctl spawn "$device" "$tmp/KeySmoke"
