#!/usr/bin/env sh
set -eu
cd "$(dirname "$0")"
mkdir -p build/classes build/test-classes
find src/main/java local/src -name '*.java' -print > build/sources.txt
javac --release 8 -encoding UTF-8 -d build/classes @build/sources.txt
jar cf build/pingvela.jar -C build/classes .
if [ "${1:-}" = test ]; then
    find src/test/java local/test -name '*.java' -print > build/test-sources.txt
    javac --release 8 -encoding UTF-8 -cp build/pingvela.jar -d build/test-classes @build/test-sources.txt
    java -cp build/pingvela.jar:build/test-classes io.pingvela.sdk.SdkTest
    java -cp build/pingvela.jar:build/test-classes io.pingvela.local.TelegramTest
fi
