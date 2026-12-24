#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
./build.sh
export JAVA_HOME="$(/usr/libexec/java_home)"
td="$(node -p "require('prebuilt-tdlib').getTdjson()")"
clang -dynamiclib -I"$JAVA_HOME/include" -I"$JAVA_HOME/include/darwin" local/bridge.c "$td" -Wl,-rpath,"$(dirname "$td")" -o build/libpingvela_td.dylib
javac --release 8 -encoding UTF-8 -cp build/pingvela.jar -d build/test-classes local/src/io/pingvela/local/Td.java local/src/io/pingvela/local/NativeTd.java local/test/NativeSmoke.java
java -Djava.library.path=build -cp build/pingvela.jar:build/test-classes io.pingvela.local.NativeSmoke
