#!/usr/bin/env bash
#
# Emberpick - build, sign and (optionally) install. No Gradle: aapt2/javac/d8/apksigner
# only. Run from this directory.
#
#   ./build.sh                 build + sign
#   ./build.sh install         also adb install -r to $ADB_TARGET (e.g. 192.168.1.20:5555)
#
# Signing key (not in this repository):
#   export EMBERPICK_KEYSTORE=/path/to/release.keystore
#   export EMBERPICK_KEYPASS=...
# If EMBERPICK_KEYPASS is unset, the password is read from KEY-INFO.txt in
# $EMBERPICK_KEYDIR (default ~/.emberpick-keys).
#
# build.ps1 does the same from PowerShell. Keep the two in step: tools/test-builds.sh
# checks that they make the same APK.

set -euo pipefail
cd "$(dirname "$0")"

# Default SDK locations for Windows, Linux and macOS, in that order.
for d in "$HOME/AppData/Local/Android/Sdk" "$HOME/Android/Sdk" "$HOME/Library/Android/sdk"; do
  [ -d "$d" ] && DEFAULT_SDK="$d" && break
done
SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-${DEFAULT_SDK:-$HOME/Android/Sdk}}}"
BT="${ANDROID_BUILD_TOOLS:-$SDK/build-tools/36.1.0}"
ANDROID_JAR="${ANDROID_JAR:-$SDK/platforms/android-34/android.jar}"
KEYDIR="${EMBERPICK_KEYDIR:-$HOME/.emberpick-keys}"
KEYSTORE="${EMBERPICK_KEYSTORE:-$KEYDIR/emberpick-release.keystore}"
KEYALIAS="${EMBERPICK_KEYALIAS:-emberpick}"
# The SDK ships .bat/.exe wrappers on Windows and plain scripts elsewhere.
tool() { if [ -e "$1.bat" ]; then echo "$1.bat"; elif [ -e "$1.exe" ]; then echo "$1.exe"; else echo "$1"; fi; }
ADB="${ADB:-$(tool "$SDK/platform-tools/adb")}"
ADB_TARGET="${ADB_TARGET:-}"      # ip:port of your TV, for ./build.sh install

MIN_SDK=22          # Fire OS 5 (Android 5.1). TYPE_ACCESSIBILITY_OVERLAY exists from 22.
TARGET_SDK=28       # Fire OS 7 (Android 9). Not raised: 29+ adds stricter background-
                    # activity-start rules, and the Home redirect starts from the background.

if [ -z "${EMBERPICK_KEYPASS:-}" ]; then
  if [ -f "$KEYDIR/KEY-INFO.txt" ]; then
    EMBERPICK_KEYPASS=$(grep -m1 '^Password:' "$KEYDIR/KEY-INFO.txt" | sed 's/^Password: *//' | awk '{print $1}')
  else
    echo "No signing key. Set EMBERPICK_KEYPASS, or see the README (Building)." >&2
    exit 1
  fi
fi

win() { cygpath -w "$1" 2>/dev/null || echo "$1"; }

echo "==> clean"
rm -rf classes dex gen app-unsigned.apk app-with-dex.apk app-aligned.apk compiled.flata
mkdir -p classes dex res/drawable-nodpi

echo "==> artwork"
java tools/MakeArt.java res/drawable-nodpi >/dev/null
java tools/MakeAppIcons.java res/drawable-nodpi >/dev/null
java tools/MakeAvatars.java res/drawable-nodpi >/dev/null
java tools/MakeLandscapes.java assets >/dev/null

echo "==> aapt2 compile"
"$BT/aapt2" compile --dir res -o compiled.flata

echo "==> aapt2 link"
# --java writes gen/.../R.java, which the code uses for strings in res/values*.
"$BT/aapt2" link -o app-unsigned.apk \
  -I "$ANDROID_JAR" \
  --manifest AndroidManifest.xml \
  -R compiled.flata \
  --min-sdk-version "$MIN_SDK" \
  --target-sdk-version "$TARGET_SDK" \
  -A assets \
  --java gen \
  --auto-add-overlay

echo "==> javac"
find src gen -name '*.java' > sources.txt
javac --release 11 -nowarn -encoding UTF-8 \
  -classpath "$(win "$ANDROID_JAR")" -d classes @sources.txt
rm -f sources.txt

echo "==> d8"
find classes -name '*.class' > classes.txt
"$(tool "$BT/d8")" --lib "$(win "$ANDROID_JAR")" --min-api "$MIN_SDK" --release \
  --output "$(win "$PWD/dex")" @classes.txt
rm -f classes.txt

echo "==> package dex"
cp app-unsigned.apk app-with-dex.apk
( cd dex && "$BT/aapt" add "../app-with-dex.apk" classes.dex >/dev/null )

echo "==> zipalign"
"$BT/zipalign" -f -p 4 app-with-dex.apk app-aligned.apk

echo "==> sign"
"$(tool "$BT/apksigner")" sign \
  --ks "$(win "$KEYSTORE")" --ks-key-alias "$KEYALIAS" \
  --ks-pass "pass:$EMBERPICK_KEYPASS" --key-pass "pass:$EMBERPICK_KEYPASS" \
  --min-sdk-version "$MIN_SDK" \
  --out emberpick.apk app-aligned.apk
"$(tool "$BT/apksigner")" verify --min-sdk-version "$MIN_SDK" emberpick.apk

VC=$(grep -o 'versionCode="[0-9]*"' AndroidManifest.xml | grep -o '[0-9]*')
VN=$(grep -o 'versionName="[^"]*"' AndroidManifest.xml | cut -d'"' -f2)
echo "==> emberpick.apk  v$VN ($VC)  $(wc -c < emberpick.apk | tr -d ' ') bytes, $(unzip -l emberpick.apk 2>/dev/null | grep -c '\.dex\|\.png\|\.arsc' || echo '?') packaged entries"

if [ "${1:-}" = "install" ]; then
  if [ -z "$ADB_TARGET" ]; then
    echo "Set ADB_TARGET=<tv-ip>:5555 for install." >&2
    exit 1
  fi
  echo "==> install to $ADB_TARGET"
  "$ADB" -s "$ADB_TARGET" install -r -d emberpick.apk
fi
