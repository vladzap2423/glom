#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=${PV_IOS_VERSION:-$(node -p "require('./package.json').version")}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -R releases/GlomMobile.xcframework "$work/"
cp -R apple/Sources "$work/"
mkdir -p "$work/Sources/GlomDirect"
cp apple/mobile/GlomMobileBinding.swift "$work/Sources/GlomDirect/"
cp apple/mobile/README.md apple/KEYS.md "$work/"
cp mobile/telegram/TDLib-LICENSE.txt mobile/CORE.md mobile/BACKUP.md mobile/NOTICES.txt "$work/"
cat > "$work/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(
 name:"Glom",
 platforms:[.iOS(.v15)],
 products:[
   .library(name:"Glom",targets:["Glom"]),
   .library(name:"GlomDirect",targets:["GlomDirect"]),
   .library(name:"GlomTelegram",targets:["GlomTelegram"])
 ],
 targets:[
   .target(name:"Glom"),
   .binaryTarget(name:"GlomMobile",path:"GlomMobile.xcframework"),
   .target(name:"GlomDirect",dependencies:["Glom","GlomMobile"],
     linkerSettings:[.linkedLibrary("resolv"),.linkedFramework("Security"),.linkedFramework("SystemConfiguration")]),
   .target(name:"GlomTelegram",dependencies:["Glom"])
 ])
SWIFT
(cd "$work" && zip -q -r direct.zip Package.swift Sources GlomMobile.xcframework README.md KEYS.md BACKUP.md NOTICES.txt CORE.md TDLib-LICENSE.txt)
mv "$work/direct.zip" "releases/glom-ios-$version.zip"
