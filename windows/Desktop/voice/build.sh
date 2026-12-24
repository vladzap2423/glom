#!/bin/bash
# Run on macOS with cmake, node and Xcode command line tools. Network is
# only used here, at build time. Keep the two manifests under review.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd -P)"
dest="$src/../../../releases/WinVoice"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"
fetch() {
  local url sha
  url="$(node -p 'require(process.argv[1])[process.argv[2]].url' "$src/sources.json" "$1")"
  sha="$(node -p 'require(process.argv[1])[process.argv[2]].sha256' "$src/sources.json" "$1")"
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 "$url" -o "$2"
  echo "$sha  $2" | shasum -a 256 -c -
}

mkdir engine compiler files
fetch engine src.tar.gz
fetch compiler llvm.tar.xz
fetch model files/ggml-base-q5_1.bin
fetch vad files/ggml-silero-v6.2.0.bin
fetch license files/LICENSE.OpenAI.txt
fetch vadLicense files/LICENSE.Silero.txt
tar -xzf src.tar.gz --strip-components=1 -C engine
tar -xf llvm.tar.xz --strip-components=1 -C compiler
cp engine/LICENSE files/LICENSE.whisper.cpp.txt
cp compiler/LICENSE.TXT files/LICENSE.LLVM.txt
cross="$work/compiler/bin/x86_64-w64-mingw32"
cmake -S "$src" -B build -DWHISPER_SOURCE="$work/engine" \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=x86_64 \
  -DCMAKE_C_COMPILER="$cross-clang" -DCMAKE_CXX_COMPILER="$cross-clang++" \
  -DCMAKE_RC_COMPILER="$cross-windres" -DBUILD_SHARED_LIBS=OFF \
  -DGGML_NATIVE=OFF -DGGML_METAL=OFF -DGGML_BLAS=OFF -DGGML_ACCELERATE=OFF \
  -DGGML_OPENMP=OFF -DGGML_AVX=OFF -DGGML_AVX2=OFF -DGGML_SSE42=OFF \
  -DGGML_F16C=OFF -DGGML_FMA=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=OFF
cmake --build build --parallel 4 --target pv-voice
cp build/pv-voice.exe files/
cd files
node - "$src/checksums.json" <<'JS'
const fs = require('node:fs')
const {createHash} = require('node:crypto')
for (const [file, hash] of Object.entries(require(process.argv[2]))) {
  const actual = createHash('sha256').update(fs.readFileSync(file)).digest('hex')
  if (actual !== hash) throw new Error(file + ': review new SHA-256 ' + actual)
}
JS
mkdir -p "$dest"
cp ./* "$dest/"
