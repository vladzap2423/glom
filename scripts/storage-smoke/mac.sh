#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
jdk=$(/usr/libexec/java_home)
cargo build --offline --locked --manifest-path core-rust/Cargo.toml
export DYLD_LIBRARY_PATH="$PWD/core-rust/target/debug"
clang -dynamiclib -I"$jdk/include" -I"$jdk/include/darwin" -Icore-rust/include android/local/storage.c "$DYLD_LIBRARY_PATH/libpingvela_core.dylib" -o "$work/libpingvela_storage.dylib"
javac --release 8 -encoding UTF-8 -d "$work" android/local/src/io/pingvela/storage/EncryptedHistory.java scripts/storage-smoke/StorageSmoke.java
java -Djava.library.path="$work" -cp "$work" StorageSmoke "$work/history.db"
dotnet run --project scripts/storage-smoke -- "$work/history.db"
