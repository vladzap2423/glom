#!/usr/bin/env bash
# macOS, Xcode tools, Go and .NET 8. No accounts, credentials or live traffic.
set -euo pipefail
cd "$(dirname "$0")/../.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/{Direct,PingVela,e2e}
cp windows/Direct/*.{cs,csproj} "$work/Direct/"
cp windows/PingVela/Models.cs "$work/PingVela/"
cp scripts/direct-smoke/{Smoke.csproj,Program.cs,fixture.m} "$work/e2e/"
(cd mobile && go build -mod=readonly -trimpath -o "$work/pingvela-direct" ./cmd/direct)
dotnet build "$work/Direct/PingVela.Direct.csproj" -c Release -o "$work/net-out"
cd "$work/e2e"
xcrun clang -dynamiclib -fobjc-arc -framework Foundation fixture.m -o mock.dylib
dotnet run --project Smoke.csproj -c Release
