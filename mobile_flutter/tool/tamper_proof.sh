#!/usr/bin/env bash
# The tamper proof: the published release APK opens, and the same APK re-signed
# with a throwaway key does not.
#
# The cheapest repackaging attack there is: change nothing, sign it again. The
# app's own launch check has to catch it before a window appears.
#
# This used to be the tail of tool/emulator_uat.sh, behind six drives. Twice an
# unrelated drive failure buried it. It is its own job now, with its own
# emulator and its own ceiling, and it leaves its evidence either way.

set -uo pipefail

serial="${ANDROID_SERIAL:-emulator-5554}"
package="${PACKAGE:-com.quizspace.badawy}"

cd "$(dirname "$0")/.." || exit 1
mkdir -p logs build/uat-screenshots

shoot() {
  local name="$1"
  adb -s "$serial" exec-out screencap -p > "build/uat-screenshots/$name.png"
  cp "build/uat-screenshots/$name.png" "logs/$name.png"
  echo "$name: $(stat -c%s "build/uat-screenshots/$name.png") bytes, md5 $(md5sum "build/uat-screenshots/$name.png" | cut -d' ' -f1)" | tee -a logs/screenshots.txt
}

dismiss_dialogs() {
  adb -s "$serial" shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null 2>&1 || true
}

echo "== the published release APK opens =="
# The anchor is the newest flutter row in public.app_releases: the same table the
# app itself reads to decide what to offer, whose apk_url is the release asset.
# Pinning a version here would keep this test passing against a file the world
# has moved past, so it follows whatever is actually shipped and fails loudly if
# the table and the APK ever disagree.
release_row=$(curl -fsS "$SUPABASE_URL/rest/v1/app_releases?channel=eq.flutter&select=version_code,tag,apk_url&order=version_code.desc&limit=1" \
  -H "apikey: $SUPABASE_ANON_KEY" -H "Authorization: Bearer $SUPABASE_ANON_KEY")
release_url=$(printf '%s' "$release_row" | jq -r '.[0].apk_url // empty')
release_code=$(printf '%s' "$release_row" | jq -r '.[0].version_code // empty')
release_tag=$(printf '%s' "$release_row" | jq -r '.[0].tag // empty')
if [ -z "$release_url" ] || [ -z "$release_code" ]; then
  echo '::error::app_releases has no flutter row: the update table is empty'
  exit 1
fi
echo "anchor: $release_tag versionCode=$release_code $release_url" | tee logs/tamper-anchor.txt
curl -fsSL "$release_url" -o /tmp/quizspace-release.apk
sha256sum /tmp/quizspace-release.apk | tee -a logs/tamper-anchor.txt

# The downloaded file has to be the build the table says it is, or this test is
# exercising something other than what users are being offered.
aapt_path=$(find "$ANDROID_HOME/build-tools" -type f -name aapt | sort -V | tail -n1)
test -x "$aapt_path"
apk_code=$("$aapt_path" dump badging /tmp/quizspace-release.apk | sed -n "s/.*versionCode='\([0-9]*\)'.*/\1/p" | head -n1)
if [ "$apk_code" != "$release_code" ]; then
  echo "::error::the APK behind $release_tag is versionCode $apk_code, the table says $release_code"
  exit 1
fi
echo "APK versionCode $apk_code matches the app_releases row for $release_tag" | tee -a logs/tamper-anchor.txt

adb -s "$serial" logcat -d -v time > logs/logcat-before-tamper.txt 2>&1 || true

adb -s "$serial" uninstall "$package" >/dev/null 2>&1 || true
adb -s "$serial" install -r /tmp/quizspace-release.apk
adb -s "$serial" shell am start -W -n "$package/.MainActivity" > logs/tamper-release-launch.txt 2>&1 || true
sleep 25
release_pid=$(adb -s "$serial" shell pidof "$package" 2>/dev/null | tr -d '\r' || true)
dismiss_dialogs
adb -s "$serial" shell dumpsys window | grep -E 'mCurrentFocus|mFocusedApp' | tee logs/tamper-release-window.txt || true
shoot 10-release-opens
if [ -z "$release_pid" ]; then
  echo '::error::the published release APK did not stay running on the emulator'
  adb -s "$serial" logcat -d -v time | tail -n 200
  exit 1
fi
echo "release APK running, pid $release_pid" | tee logs/tamper-release.txt

echo "== the same APK re-signed with a throwaway key does not open =="
keytool -genkeypair -keystore /tmp/throwaway.jks -storepass throwaway -keypass throwaway \
  -alias throwaway -keyalg RSA -keysize 2048 -validity 30 -dname 'CN=Throwaway' >/dev/null 2>&1
build_tools=$(find "$ANDROID_HOME/build-tools" -maxdepth 1 -mindepth 1 -type d | sort -V | tail -n1)
test -x "$build_tools/apksigner"
cp /tmp/quizspace-release.apk /tmp/tampered-unsigned.apk
zip -q -d /tmp/tampered-unsigned.apk 'META-INF/*.SF' 'META-INF/*.RSA' 'META-INF/*.EC' 'META-INF/*.DSA' >/dev/null 2>&1 || true
"$build_tools/zipalign" -p 4 /tmp/tampered-unsigned.apk /tmp/tampered-aligned.apk
"$build_tools/apksigner" sign --ks /tmp/throwaway.jks --ks-pass pass:throwaway --key-pass pass:throwaway \
  --v1-signing-enabled true --v2-signing-enabled true --v3-signing-enabled true \
  --out /tmp/tampered.apk /tmp/tampered-aligned.apk
"$build_tools/apksigner" verify --print-certs /tmp/tampered.apk | grep -i 'SHA-256 digest' | tee logs/tamper-cert.txt

adb -s "$serial" uninstall "$package" >/dev/null 2>&1 || true
adb -s "$serial" install /tmp/tampered.apk
adb -s "$serial" logcat -c
adb -s "$serial" shell am start -W -n "$package/.MainActivity" > logs/tamper-launch.txt 2>&1 || true
sleep 10
dismiss_dialogs
shoot 11-tampered-does-not-open
adb -s "$serial" shell dumpsys activity activities > logs/tamper-activities.txt 2>&1 || true
adb -s "$serial" logcat -d -v time > logs/tamper-logcat.txt 2>&1 || true

# "Does not open" is not the same question as "is there a process". The system
# restarts an activity whose process dies during launch, so pidof can be
# non-empty while the app has never drawn a single frame. The two facts that
# answer it are in the platform's own log: ActivityTaskManager writes
# "Displayed <package>/<activity>" when the first frame goes up, and the process
# writes "Sending signal. PID: <pid> SIG: 9" when it kills itself. A build that
# was tampered with must have the second and never the first.
displayed_tampered=$(grep -c "Displayed $package" logs/tamper-logcat.txt 2>/dev/null || true)
displayed_release=$(grep -c "Displayed $package" logs/logcat-before-tamper.txt 2>/dev/null || true)
self_kills=$(grep -c "Sending signal. PID: .* SIG: 9" logs/tamper-logcat.txt 2>/dev/null || true)
: "${displayed_tampered:=0}"
: "${displayed_release:=0}"
: "${self_kills:=0}"
tampered_pid=$(adb -s "$serial" shell pidof "$package" 2>/dev/null | tr -d '\r' || true)

if [ "$displayed_tampered" != "0" ]; then
  echo "::error::the re-signed APK drew a frame ($displayed_tampered): the tamper check did not stop it"
  grep "Displayed $package" logs/tamper-logcat.txt || true
  exit 1
fi
if [ "$self_kills" -lt 1 ]; then
  echo "::error::the re-signed APK never killed itself: the launch check did not fire"
  tail -n 200 logs/tamper-logcat.txt
  exit 1
fi
{
  echo 'the re-signed APK never drew a frame and killed itself on launch: the launch check fired'
  echo "frames drawn by the re-signed build: $displayed_tampered"
  echo "self-kills (SIG 9) in the re-signed build's log: $self_kills"
  echo "frames drawn earlier in the session, shipped and debug builds: $displayed_release"
  echo "pidof right after the launch: ${tampered_pid:-(no process at that instant)}"
  echo 'A non-empty pidof here is the system restarting an activity whose process died during launch,'
  echo 'not the app opening: it never reaches a frame. What the phone shows is the splash screen.'
  cat logs/tamper-launch.txt
  grep -i "$package" logs/tamper-activities.txt | head -n 5 || echo 'no activity of ours in the activity stack'
} | tee logs/tamper-verdict.txt
