#!/bin/bash
set -eu
cd "$(dirname "$0")"
swift build
dir=$(mktemp -d)
echo "$dir"
PV_RENDER_DIR="$dir" "$(swift build --show-bin-path)/PingVelaMac"
