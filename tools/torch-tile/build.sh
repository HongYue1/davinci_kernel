#!/bin/bash
# Builds torch-tile.apk without Gradle: aapt2 + javac + d8 + zipalign + apksigner.
# Needs: JDK 17+, Android SDK with platforms;android-34 and build-tools;34.0.0.
set -euo pipefail
cd "$(dirname "$0")"
SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Android/Sdk}}"
BT="$SDK/build-tools/34.0.0"
JAR="$SDK/platforms/android-34/android.jar"
# Keep the key outside git: whoever has it can sign an update that inherits the root grant.
KS="${KEYSTORE:-$HOME/.android/debug.keystore}"
OUT=build
rm -rf "$OUT"; mkdir -p "$OUT/gen" "$OUT/classes" "$OUT/dex"

"$BT/aapt2" compile --dir res -o "$OUT/res.zip"
"$BT/aapt2" link -I "$JAR" --manifest AndroidManifest.xml \
    --min-sdk-version 33 --target-sdk-version 34 \
    --java "$OUT/gen" -o "$OUT/base.apk" "$OUT/res.zip"

javac -source 8 -target 8 -Xlint:-options -encoding UTF-8 \
    -classpath "$JAR" -d "$OUT/classes" \
    $(find "$OUT/gen" src -name '*.java')
"$BT/d8" --release --min-api 33 --lib "$JAR" --output "$OUT/dex" \
    $(find "$OUT/classes" -name '*.class')

cp "$OUT/base.apk" "$OUT/unsigned.apk"
(cd "$OUT/dex" && zip -q -j ../unsigned.apk classes.dex)
"$BT/zipalign" -f -p 4 "$OUT/unsigned.apk" "$OUT/aligned.apk"

if [ ! -f "$KS" ]; then
    mkdir -p "$(dirname "$KS")"
    keytool -genkeypair -keystore "$KS" -storepass android -keypass android \
        -alias androiddebugkey -dname "CN=Android Debug,O=Android,C=US" \
        -keyalg RSA -keysize 2048 -validity 10000 >/dev/null
fi
"$BT/apksigner" sign --ks "$KS" --ks-pass pass:android --key-pass pass:android \
    --out torch-tile.apk "$OUT/aligned.apk"
"$BT/apksigner" verify --min-sdk-version 33 torch-tile.apk
ls -l torch-tile.apk
