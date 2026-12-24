#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
cargo build --offline --locked --target-dir target
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cc -std=c11 -Wall -Wextra -Werror -Iinclude tests/smoke.c \
  -Ltarget/debug -lpingvela_core "-Wl,-rpath,$PWD/target/debug" -o "$tmp/smoke"
"$tmp/smoke" "$tmp/history.db"
