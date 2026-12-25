#!/bin/bash
# Bundle a relocatable copy of the pinned Homebrew bottles, without installing globally.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="${1:-$root/releases/PingVelaMacSDK/Telegram}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cache="$(brew --cache)"
for pkg in tdlib--1.8.71 openssl@4--4.1.1; do
  if [[ ! -f "$cache/$pkg" ]]; then HOMEBREW_NO_AUTO_UPDATE=1 brew fetch --force-bottle "${pkg%%--*}"; fi
done
(cd "$cache" && shasum -a 256 -c <<'SUM'
33a544e4c26142cedbd0f45bc8060c229606b73dcf28790261e8f7de24c9ae67  tdlib--1.8.71
a7fa87b8faa4ae940da7f0f02121d5f6fbfe9927902ee34b74b89b370ac06d33  openssl@4--4.1.1
SUM
)
tar -xzf "$cache/tdlib--1.8.71" -C "$tmp"
tar -xzf "$cache/openssl@4--4.1.1" -C "$tmp"
mkdir -p "$out"
cp "$root/mobile/telegram/"{README.md,TDLib-LICENSE.txt} "$out/"
cp "$tmp/openssl@4/4.1.1/LICENSE.txt" "$out/OpenSSL-LICENSE.txt"
cp -fL "$tmp/tdlib/1.8.71/lib/libtdjson.dylib" "$tmp/openssl@4/4.1.1/lib/"{libssl.4,libcrypto.4}.dylib "$out/"
for lib in "$out"/*.dylib; do
  chmod u+w "$lib"
  codesign --remove-signature "$lib"
  install_name_tool -id "@rpath/$(basename "$lib")" "$lib"
  while read -r dep; do
    install_name_tool -change "$dep" "@loader_path/$(basename "$dep")" "$lib"
  done < <(otool -L "$lib" | awk '$1 ~ /^@@HOMEBREW/ {print $1}')
  codesign -f -s - "$lib"
  codesign --verify --strict "$lib"
done
