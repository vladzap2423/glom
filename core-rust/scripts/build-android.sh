#!/bin/sh
set -eu

ndk="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
if [ -z "$ndk" ]; then
    echo "Set ANDROID_NDK_HOME to an installed Android NDK r28 or newer." >&2
    exit 2
fi
ndk="$(cd "$ndk" && pwd)"

case "$(uname -s)" in
    Darwin) host=darwin-x86_64 ;;
    Linux)
        if [ "$(uname -m)" != x86_64 ]; then
            echo "The Linux NDK prebuilt toolchain requires an x86_64 host." >&2
            exit 2
        fi
        host=linux-x86_64 ;;
    *) echo "Use a macOS or Linux x86_64 host to build Android." >&2; exit 2 ;;
esac
tools="$ndk/toolchains/llvm/prebuilt/$host/bin"

cd "$(dirname "$0")/.."
for abi in arm64-v8a x86_64; do
    case "$abi" in
        arm64-v8a) rust_target=aarch64-linux-android; cargo_target=AARCH64_LINUX_ANDROID ;;
        x86_64) rust_target=x86_64-linux-android; cargo_target=X86_64_LINUX_ANDROID ;;
    esac
    compiler="$tools/${rust_target}23-clang"
    target_env="$(echo "$rust_target" | tr '-' '_')"
    if [ ! -x "$compiler" ] || [ ! -x "$tools/llvm-readelf" ]; then
        echo "Android NDK toolchain is missing for $abi under $tools." >&2
        exit 2
    fi

    env "CARGO_TARGET_${cargo_target}_LINKER=$compiler" \
        "CARGO_TARGET_${cargo_target}_RUSTFLAGS=-C link-arg=-Wl,-soname,libpingvela_core.so -C link-arg=-Wl,-z,max-page-size=16384" \
        "CC_${target_env}=$compiler" "AR_${target_env}=$tools/llvm-ar" \
        "RANLIB_${target_env}=$tools/llvm-ranlib" \
        cargo build --offline --locked --release --target-dir target --target "$rust_target"

    output="$PWD/target/android-release/jniLibs/$abi"
    mkdir -p "$output"
    cp "target/$rust_target/release/libpingvela_core.so" "$output"
    "$compiler" -std=c11 -O2 -fPIC -shared -Iinclude ../android/local/storage.c \
        -L"$output" -lpingvela_core \
        -Wl,-z,defs -Wl,-z,max-page-size=16384 -Wl,-soname,libpingvela_storage.so \
        -o "$output/libpingvela_storage.so"
    "$tools/llvm-readelf" -d "$output/libpingvela_storage.so" |
        grep -F 'Shared library: [libpingvela_core.so]'
done

mkdir -p target/android-release/include
cp include/pingvela_core.h target/android-release/include/
