#!/usr/bin/env bash
set -euo pipefail
# Requires Go 1.27+, Zig on PATH (or ZIG pointing to the executable), and .NET 8.
root="$(cd "$(dirname "$0")/../.." && pwd)"
export ZIG="$(command -v "${ZIG:-zig}")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/cc" <<'WRAPPER'
#!/bin/sh
exec "$ZIG" cc -target x86_64-windows-gnu "$@"
WRAPPER
cat > "$tmp/cxx" <<'WRAPPER'
#!/bin/sh
exec "$ZIG" c++ -target x86_64-windows-gnu "$@"
WRAPPER
chmod +x "$tmp/cc" "$tmp/cxx"
mkdir -p "$root/releases/WinDirect"
(cd "$root/mobile" && GOOS=windows GOARCH=amd64 CGO_ENABLED=1 CC="$tmp/cc" CXX="$tmp/cxx" go build -mod=readonly -trimpath -o "$root/releases/WinDirect/pingvela-direct.exe" ./cmd/direct)
dotnet build "$root/windows/Direct/PingVela.Direct.csproj" -c Release -o "$root/releases/WinDirect"
