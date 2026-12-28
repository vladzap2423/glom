#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
tools="${ANDROID_HOME:?Set ANDROID_HOME}/build-tools/35.0.0"
platform="$ANDROID_HOME/platforms/android-35/android.jar"
src=examples/android-app
mkdir -p "$d/classes" "$d/dex" releases
unzip -q "${PV_AAR:-releases/glom-mobile-lab.aar}" -d "$d/aar"
javac --release 8 -encoding UTF-8 -cp "$platform:$d/aar/classes.jar" -d "$d/classes" "$src"/src/io/glom/lab/*.java
jar cf "$d/app.jar" -C "$d/classes" .
"$tools/d8" --min-api 26 --lib "$platform" --output "$d/dex" "$d/app.jar" "$d/aar/classes.jar"
"$tools/aapt2" compile --dir "$src/res" -o "$d/resources.zip"
"$tools/aapt2" link -I "$platform" --manifest "$src/AndroidManifest.xml" -o "$d/base.apk" "$d/resources.zip"
cp -R "$d/aar/jni" "$d/dex/lib"
(cd "$d/dex" && zip -q -r ../base.apk classes.dex lib)
"$tools/zipalign" -f -P 16 4 "$d/base.apk" "$d/app.apk"
sign="${PV_LAB_SIGN_DIR:-$HOME/.glom-lab/signing}"
if [[ -z "${PV_LAB_SIGN_DIR:-}" && ! -d "$sign" && -d "$HOME/.pingvela-lab/signing" ]]; then
    sign="$HOME/.pingvela-lab/signing"
fi
mkdir -p "$sign"
if [[ ! -e "$sign/lab.p12" && ! -e "$sign/password" ]]; then
    openssl rand -hex 32 > "$sign/password"
    keytool -genkeypair -storetype PKCS12 -keystore "$sign/lab.p12" -storepass:file "$sign/password" -alias lab -keyalg RSA -keysize 3072 -validity 3650 -dname "CN=Glom Lab"
fi
"$tools/apksigner" sign --ks "$sign/lab.p12" --ks-pass "file:$sign/password" "$d/app.apk"
"$tools/apksigner" verify "$d/app.apk"
mv "$d/app.apk" releases/Glom-Lab.apk
echo "releases/Glom-Lab.apk"
