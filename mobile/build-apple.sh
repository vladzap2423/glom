#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p ../releases
gomobile bind -target=ios/arm64,iossimulator/arm64,iossimulator/amd64 -iosversion=15.0 -prefix=PV -o ../releases/PingVelaMobile.xcframework ./bridge
