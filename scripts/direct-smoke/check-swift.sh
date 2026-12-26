#!/usr/bin/env bash
# Accept a built local macOS SDK directory. No live service or account required.
set -euo pipefail
sdk="$(cd "${1:?Pass the directory of the macOS SDK}" && pwd)"
cd "$(dirname "$0")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/Sources/Probe"
cp Recovery.swift "$work/Sources/Probe/main.swift"
xcrun clang -dynamiclib -fobjc-arc -framework Foundation fixture.m -o "$work/mock.dylib"
cd "$work"
ln -s "$sdk" Direct
cat > Package.swift <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Probe", platforms: [.macOS(.v13)],
  dependencies: [.package(path: "Direct")],
  targets: [.executableTarget(name: "Probe", dependencies: [
    .product(name: "PingVelaDirect", package: "Direct"),
    .product(name: "PingVela", package: "Direct")
  ])])
SWIFT
swift run Probe
