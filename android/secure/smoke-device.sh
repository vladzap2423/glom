#!/bin/sh
# Runs on a disposable Android emulator with the pre-built Rust JNI libraries.
set -eu
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
pkg=io.pingvela.test.storage
installed=false
cleanup() {
  if [ "$installed" = true ]; then adb uninstall "$pkg" >/dev/null || true; fi
  rm -rf "$work"
}
trap cleanup EXIT
tools="$ANDROID_HOME/build-tools/35.0.0"
platform="$ANDROID_HOME/platforms/android-35/android.jar"
mkdir -p "$work/classes" "$work/dex"
cat > "$work/AndroidManifest.xml" <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="io.pingvela.test.storage">
  <uses-sdk android:minSdkVersion="26" android:targetSdkVersion="35"/>
  <application android:debuggable="true" android:extractNativeLibs="true" android:allowBackup="false" />
  <instrumentation android:name="io.pingvela.secure.DeviceTest" android:targetPackage="io.pingvela.test.storage"/>
</manifest>
XML
javac --release 8 -encoding UTF-8 -cp "$platform" -d "$work/classes" \
 android/secure/src/main/java/io/pingvela/secure/*.java \
 android/secure/src/androidTest/java/io/pingvela/secure/*.java \
 android/local/src/io/pingvela/storage/EncryptedHistory.java
jar cf "$work/classes.jar" -C "$work/classes" .
"$tools/d8" --min-api 26 --lib "$platform" --output "$work/dex" "$work/classes.jar"
"$tools/aapt2" link -I "$platform" --manifest "$work/AndroidManifest.xml" -o "$work/base.apk"
cp -R core-rust/target/android-release/jniLibs "$work/dex/lib"
(cd "$work/dex" && zip -q -r ../base.apk classes.dex lib)
"$tools/zipalign" -f 4 "$work/base.apk" "$work/app.apk"
keytool -genkeypair -keystore "$work/test.jks" -storepass android -keypass android -alias test -keyalg RSA -validity 1 -dname CN=Test
"$tools/apksigner" sign --ks "$work/test.jks" --ks-pass pass:android "$work/app.apk"
adb install "$work/app.apk" || exit 1
installed=true
adb shell am instrument -w "$pkg/io.pingvela.secure.DeviceTest" | tee "$work/output"
grep -q 'result=PINGVELA_DEVICE_PASS' "$work/output"
