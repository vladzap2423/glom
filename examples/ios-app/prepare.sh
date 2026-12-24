#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
zip="${PV_IOS_SDK:-../../releases/pingvela-ios-lab.zip}"
if [ ! -e SDK ]; then
    temp=$(mktemp -d .sdk.XXXXXX)
    trap 'rm -rf "$temp"' EXIT
    unzip -q "$zip" -d "$temp"
    mv "$temp" SDK
fi
test -f SDK/Package.swift
if [ ! -e Local.xcconfig ]; then
    team=$(security find-certificate -c 'Apple Development' -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null | sed -En 's/.*OU *= *([A-Z0-9]{10}).*/\1/p' || true)
    if [[ "$team" =~ ^[A-Z0-9]{10}$ ]]; then
        printf 'DEVELOPMENT_TEAM = %s\n' "$team" > Local.xcconfig
    fi
fi
