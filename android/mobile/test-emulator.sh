#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
d=$(mktemp -d)
pkg=io.pingvela.check
installed=false
cleanup(){
 if [ "$installed" = true ]; then adb uninstall "$pkg" >/dev/null || true; fi
 rm -rf "$d"
}
trap cleanup EXIT
tools="$ANDROID_HOME/build-tools/35.0.0"
platform="$ANDROID_HOME/platforms/android-35/android.jar"
mkdir -p "$d/classes" "$d/dex"
cat > "$d/AndroidManifest.xml" <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="io.pingvela.check">
  <uses-sdk android:minSdkVersion="26" android:targetSdkVersion="35"/>
  <uses-permission android:name="android.permission.INTERNET"/>
  <application android:debuggable="true" android:extractNativeLibs="true" android:allowBackup="false" />
  <instrumentation android:name="io.pingvela.check.MobileCheck" android:targetPackage="io.pingvela.check"/>
</manifest>
XML
unzip -q releases/pingvela-mobile.aar -d "$d/aar"
javac --release 8 -encoding UTF-8 -cp "$platform:$d/aar/classes.jar" -d "$d/classes" \
 android/secure/src/androidTest/java/io/pingvela/secure/KeystoreMasterKeySmoke.java android/mobile/MobileCheck.java
jar cf "$d/test.jar" -C "$d/classes" .
"$tools/d8" --min-api 26 --lib "$platform" --output "$d/dex" "$d/test.jar" "$d/aar/classes.jar"
"$tools/aapt2" link -I "$platform" --manifest "$d/AndroidManifest.xml" -o "$d/base.apk"
cp -R "$d/aar/jni" "$d/dex/lib"
(cd "$d/dex" && zip -q -r ../base.apk classes.dex lib)
"$tools/zipalign" -f 4 "$d/base.apk" "$d/app.apk"
keytool -genkeypair -keystore "$d/test.jks" -storepass android -keypass android -alias test -keyalg RSA -validity 1 -dname CN=Test
"$tools/apksigner" sign --ks "$d/test.jks" --ks-pass pass:android "$d/app.apk"
if [[ "${1:-}" = --build-only ]]; then echo "APK build OK";exit 0;fi
[[ "$(adb shell getprop ro.kernel.qemu | tr -d '\r')" = 1 ]] || { echo "Use a disposable emulator";exit 1; }
adb install "$d/app.apk"
installed=true
qr=0
[[ "${1:-}" = --qr ]] && qr=1
adb shell am instrument -w -e qr "$qr" "$pkg/io.pingvela.check.MobileCheck" | tee "$d/log"
grep -q 'result=PINGVELA_.*_PASS' "$d/log"
grep -q 'INSTRUMENTATION_CODE: -1' "$d/log"
