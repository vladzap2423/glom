#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=${PV_IOS_VERSION:-$(node -p "require('./package.json').version")}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -R releases/PingVelaMobile.xcframework "$work/"
cp -R apple/Sources "$work/"
mkdir -p "$work/Sources/PingVelaDirect"
cp apple/mobile/PingVelaMobileBinding.swift "$work/Sources/PingVelaDirect/"
cp apple/mobile/README.md apple/KEYS.md "$work/"
cp mobile/telegram/TDLib-LICENSE.txt mobile/CORE.md mobile/BACKUP.md mobile/NOTICES.txt "$work/"
cat > "$work/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(
 name:"PingVela",
 platforms:[.iOS(.v15)],
 products:[
   .library(name:"PingVela",targets:["PingVela"]),
   .library(name:"PingVelaDirect",targets:["PingVelaDirect"]),
   .library(name:"PingVelaTelegram",targets:["PingVelaTelegram"])
 ],
 targets:[
   .target(name:"PingVela"),
   .binaryTarget(name:"PingVelaMobile",path:"PingVelaMobile.xcframework"),
   .target(name:"PingVelaDirect",dependencies:["PingVela","PingVelaMobile"],
     linkerSettings:[.linkedLibrary("resolv"),.linkedFramework("Security"),.linkedFramework("SystemConfiguration")]),
   .target(name:"PingVelaTelegram",dependencies:["PingVela"])
 ])
SWIFT
(cd "$work" && zip -q -r direct.zip Package.swift Sources PingVelaMobile.xcframework README.md KEYS.md BACKUP.md NOTICES.txt CORE.md TDLib-LICENSE.txt)
mv "$work/direct.zip" "releases/pingvela-ios-$version.zip"
