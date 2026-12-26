#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
# Do not silently replace a previously prepared SDK or a developer's local changes.
direct="../../releases/pingvela-ios-direct-build10.zip"
validate_sdk() {
    test -f "$1/Package.swift" &&
        test -d "$1/PingVelaMobile.xcframework" &&
        grep -q "public let retryAfterMs:" "$1/Sources/PingVela/Models.swift" &&
        grep -q 'public func changeBatch(' "$1/Sources/PingVela/PingVela.swift" &&
        grep -q 'public func chatsByKeys(' "$1/Sources/PingVela/PingVela.swift"
}
if [ ! -e SDK ]; then
    zip="${PV_IOS_SDK:-$direct}"
    if [ -z "${PV_IOS_SDK:-}" ] && [ ! -f "$direct" ]; then
        zip="../../releases/pingvela-ios-$(node -p "require('../../package.json').version").zip"
    fi
    if [ ! -f "$zip" ]; then
        echo 'Set PV_IOS_SDK to a PingVela iOS Direct archive or build mobile/package-apple.sh first.' >&2
        exit 1
    fi
    if [ "$zip" = "$direct" ]; then
        printf '%s  %s\n' '212b157b252b7638f49bca876507dcf5b9854bb0b21215997d5ad3724e535753' "$zip" | shasum -a 256 -c -
    fi
    temp=$(mktemp -d .sdk.XXXXXX)
    trap 'rm -rf "$temp"' EXIT
    unzip -q "$zip" -d "$temp"
    validate_sdk "$temp" || { echo 'Unsupported iOS Direct SDK.' >&2; exit 1; }
    mv "$temp" SDK
fi
validate_sdk SDK || {
    echo 'Existing SDK is incompatible. Move SDK to a backup location and rerun prepare.sh.' >&2
    exit 1
}
if [ ! -e Local.xcconfig ]; then
    team=$(security find-certificate -c 'Apple Development' -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null | sed -En 's/.*OU *= *([A-Z0-9]{10}).*/\1/p' || true)
    if [[ "$team" =~ ^[A-Z0-9]{10}$ ]]; then
        printf 'DEVELOPMENT_TEAM = %s\n' "$team" > Local.xcconfig
    fi
fi
