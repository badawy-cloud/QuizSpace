#!/usr/bin/env bash
# The whole emulator session for the "Android Emulator UAT" workflow, in one
# script.
#
# It is a script rather than an inline `script:` block because
# reactivecircus/android-emulator-runner runs each line of that block in its own
# `sh -c`: a `cd` does not carry to the next line and a multi-line `if` breaks.
# One `bash` call keeps `set -e`, keeps the working directory, and keeps the
# failure of any step a failure of the run.
#
# What it does, in order:
#   1. records what the emulator is (API level, release, screen);
#   2. installs the debug APK, launches it, and screenshots what appears;
#   3. drives the two integration tests (launch and sign-in screen; open a quiz,
#      answer it, reach the verdict), keeping their screenshots;
#   4. the tamper proof: the published release APK opens, a copy re-signed with a
#      throwaway key does not;
#   5. fails the run if the app crashed, and keeps logcat either way.

set -euo pipefail

# A cancelled run used to leave a live integration drive behind on the runner:
# the emulator went away, the driver kept waiting on it, and only the runner's
# own cleanup took the process down. Take our own processes with us instead, and
# stop the frame sampler, whatever way this script ends.
cleanup() {
  local code=$?
  rm -f /tmp/uat-device-sampler 2>/dev/null || true
  # Only this script's own children. A pattern match on the command line also
  # matches the `sh -c` that invoked this script, whose line carries the drive
  # targets, and killing that takes the run down with a null exit code.
  local kids
  kids=$(pgrep -P "$$" 2>/dev/null || true)
  if [ -n "$kids" ]; then kill $kids 2>/dev/null || true; fi
  return $code
}
trap cleanup EXIT INT TERM

# A screenshot is only evidence if something says what it is. Every capture is
# followed by its size and digest in the log, so a run that produced a blank
# 2 KB frame is not mistaken for one that produced a real screen.
shoot() {
  local name="$1"
  adb exec-out screencap -p > "build/uat-screenshots/$name.png"
  cp "build/uat-screenshots/$name.png" "logs/$name.png"
  echo "$name: $(stat -c%s "build/uat-screenshots/$name.png") bytes, md5 $(md5sum "build/uat-screenshots/$name.png" | cut -d' ' -f1)" | tee -a logs/screenshots.txt
}

cd "$(dirname "$0")/.."
mkdir -p logs build/uat-screenshots

# A Flutter surface capture has no system bars in it, so the bars have to be
# photographed by the phone. The UAT harness holds each themed frame for six
# seconds; this samples the real display every two seconds while that drive
# runs, so every held frame lands in the artifact several times with the status
# and navigation bars drawn over it.
sampler_pid=''
start_device_sampler() {
  mkdir -p logs/device-frames
  rm -f logs/device-frames/*.png
  : > /tmp/uat-device-sampler
  (
    n=0
    while [ -f /tmp/uat-device-sampler ] && [ "$n" -lt 150 ]; do
      n=$((n + 1))
      adb exec-out screencap -p > "logs/device-frames/$(printf '%03d' "$n")-$(date +%s).png" 2>/dev/null || true
      sleep 2
    done
  ) &
  sampler_pid=$!
}
stop_device_sampler() {
  rm -f /tmp/uat-device-sampler
  if [ -n "$sampler_pid" ]; then wait "$sampler_pid" 2>/dev/null || true; fi
  echo "device frames: $(ls logs/device-frames/*.png 2>/dev/null | wc -l)" | tee -a logs/screenshots.txt
}

echo "== the emulator =="
adb devices | tee logs/adb-devices.txt
adb shell getprop ro.build.version.sdk | tee logs/emulator-api-level.txt
adb shell getprop ro.build.version.release | tee logs/emulator-android-release.txt
adb shell wm size | tee logs/emulator-screen-size.txt
ls -l build/app/outputs/flutter-apk/ | tee logs/apk.txt

echo "== the app under test opens =="
adb logcat -c
# A snapshot-restored emulator can arrive with an app already installed. Installing over it
# with a lower versionCode fails with INSTALL_FAILED_VERSION_DOWNGRADE, and the drives then run
# against whatever binary was already on the device: a stale install must never decide a test
# result. Remove it first, then install the bytes this run is about.
adb uninstall "$PACKAGE" >/dev/null 2>&1 || true
uat_apk="${UAT_APK_PATH:-build/app/outputs/flutter-apk/app-debug.apk}"
echo "installing $uat_apk" | tee logs/apk-under-test.txt
sha256sum "$uat_apk" | tee -a logs/apk-under-test.txt
adb install -r "$uat_apk"
adb shell monkey -p "$PACKAGE" -c android.intent.category.LAUNCHER 1
sleep 35
app_pid=$(adb shell pidof "$PACKAGE" | tr -d '\r')
echo "$app_pid" | tee logs/app-pid.txt
# Which window is actually on screen, from the system rather than from us.
adb shell dumpsys window | grep -E 'mCurrentFocus|mFocusedApp' | tee logs/cold-launch-window.txt
shoot 00-cold-launch
if [ -z "$app_pid" ]; then
  echo '::error::the app was not running 35s after launch'
  adb logcat -d -v time | tail -n 200
  exit 1
fi

echo "== integration tests =="
# The drives install the app they are told to; without this they would build and install their
# own debug APK and quietly test a different binary from the one the run is about.
drive_apk_arg=()
if [ -n "${UAT_APK_PATH:-}" ]; then drive_apk_arg=(--use-application-binary="$UAT_APK_PATH"); fi
# The drives still gate the run, but a failing drive must not hide the tamper
# proof: that section is the one that answers "does a re-signed build open", and
# it has been buried twice by an unrelated test failure. Its result is recorded
# here and turned into a failure at the end, after the tamper evidence is taken.
if [ "${UAT_SKIP_DRIVES:-false}" = "true" ]; then
  # The proof below is the point of the run when this is on: the drives are
  # skipped, and nothing here pretends they passed.
  drives_ok=1
  echo "== integration tests skipped (UAT_SKIP_DRIVES=true) =="
  echo "the three drives did not run; the release-APK proof below still did" | tee -a logs/screenshots.txt
else
drives_ok=1
start_device_sampler
if ! flutter drive "${drive_apk_arg[@]}" \
  --driver=integration_test/integration_test_driver.dart \
  --target=integration_test/app_uat_test.dart \
  -d emulator-5554 \
  --dart-define=SUPABASE_URL="$SUPABASE_URL" \
  --dart-define=SUPABASE_ANON_KEY="$SUPABASE_ANON_KEY" \
  --dart-define=AI_WORKER_URL="$AI_WORKER_URL" \
  --dart-define=GOOGLE_SERVER_CLIENT_ID="$GOOGLE_SERVER_CLIENT_ID" \
  --dart-define=UAT_EMAIL="$UAT_EMAIL" \
  --dart-define=UAT_PASSWORD="$UAT_PASSWORD" \
  --dart-define=SECRET_WORD_REFERENCE_LAYOUT="$SECRET_WORD_REFERENCE_LAYOUT"
then
  drives_ok=0
  echo '::error::the sign-in and launch drive failed'
fi
stop_device_sampler

# The word board, played with a real drag: one finger across the letters finds
# a word, and after the last word the pool under the riddle is the cells the
# board left over. It runs on the device because the gesture is the thing under
# test.
if ! flutter drive "${drive_apk_arg[@]}" \
  --driver=integration_test/integration_test_driver.dart \
  --target=integration_test/secret_word_flow_test.dart \
  -d emulator-5554 \
  --dart-define=SUPABASE_URL="$SUPABASE_URL" \
  --dart-define=SUPABASE_ANON_KEY="$SUPABASE_ANON_KEY" \
  --dart-define=AI_WORKER_URL="$AI_WORKER_URL" \
  --dart-define=GOOGLE_SERVER_CLIENT_ID="$GOOGLE_SERVER_CLIENT_ID" \
  --dart-define=SECRET_WORD_REFERENCE_LAYOUT="$SECRET_WORD_REFERENCE_LAYOUT"
then
  drives_ok=0
  echo '::error::the secret word drag drive failed'
fi

if ! flutter drive "${drive_apk_arg[@]}" \
  --driver=integration_test/integration_test_driver.dart \
  --target=integration_test/quiz_flow_test.dart \
  -d emulator-5554 \
  --dart-define=SUPABASE_URL="$SUPABASE_URL" \
  --dart-define=SUPABASE_ANON_KEY="$SUPABASE_ANON_KEY" \
  --dart-define=AI_WORKER_URL="$AI_WORKER_URL" \
  --dart-define=GOOGLE_SERVER_CLIENT_ID="$GOOGLE_SERVER_CLIENT_ID"
then
  drives_ok=0
  echo '::error::the quiz flow drive failed'
fi
fi

# A member created the way a member creates one. Only when an address is supplied: this writes a
# real account, so a run nobody asked for must not do it.
if [ -n "${UAT_SIGNUP_EMAIL:-}" ]; then
  if ! flutter drive "${drive_apk_arg[@]}" \
    --driver=integration_test/integration_test_driver.dart \
    --target=integration_test/signup_uat_test.dart \
    -d emulator-5554 \
    --dart-define=SUPABASE_URL="$SUPABASE_URL" \
    --dart-define=SUPABASE_ANON_KEY="$SUPABASE_ANON_KEY" \
    --dart-define=AI_WORKER_URL="$AI_WORKER_URL" \
    --dart-define=GOOGLE_SERVER_CLIENT_ID="$GOOGLE_SERVER_CLIENT_ID" \
    --dart-define=UAT_SIGNUP_EMAIL="$UAT_SIGNUP_EMAIL" \
    --dart-define=UAT_SIGNUP_PASSWORD="$UAT_SIGNUP_PASSWORD"
  then
    drives_ok=0
    echo '::error::the in-app sign-up drive failed'
  fi
fi

# ---- tamper proof: the shipped APK opens, a re-signed copy does not ----------
# The cheapest repackaging attack there is: change nothing, sign it again. The
# app's own launch check has to catch it before a window appears.

# A slow emulator raises "isn't responding" dialogs that land on top of a
# screenshot and make the evidence unreadable. Ask the system to close them
# before every capture; a no-op on a device that has none.
dismiss_system_dialogs() {
  adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null 2>&1 || true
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

# The debug run's log is kept before the tampered launch clears logcat, so the
# crash check at the end still covers the whole session.
adb logcat -d -v time > logs/logcat-before-tamper.txt 2>&1 || true

adb uninstall "$PACKAGE" >/dev/null 2>&1 || true
adb install -r /tmp/quizspace-release.apk
adb shell monkey -p "$PACKAGE" -c android.intent.category.LAUNCHER 1
sleep 35
release_pid=$(adb shell pidof "$PACKAGE" 2>/dev/null | tr -d '\r' || true)
dismiss_system_dialogs
adb shell dumpsys window | grep -E 'mCurrentFocus|mFocusedApp' | tee logs/tamper-release-window.txt || true
shoot 10-release-opens
if [ -z "$release_pid" ]; then
  echo '::error::the published release APK did not stay running on the emulator'
  adb logcat -d -v time | tail -n 200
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

adb uninstall "$PACKAGE" >/dev/null 2>&1 || true
adb install /tmp/tampered.apk
adb logcat -c
adb shell am start -W -n "$PACKAGE/.MainActivity" > logs/tamper-launch.txt 2>&1 || true
sleep 10
dismiss_system_dialogs
shoot 11-tampered-does-not-open
adb shell dumpsys activity activities > logs/tamper-activities.txt 2>&1 || true
adb logcat -d -v time > logs/tamper-logcat.txt 2>&1 || true

# "Does not open" is not the same question as "is there a process". The system
# restarts an activity whose process dies during launch, so pidof can be
# non-empty while the app has never drawn a single frame. The two facts that
# answer it are in the platform's own log: ActivityTaskManager writes
# "Displayed <package>/<activity>" when the first frame goes up, and the process
# writes "Sending signal. PID: <pid> SIG: 9" when it kills itself. A build that
# was tampered with must have the second and never the first.
displayed_tampered=$(grep -c "Displayed $PACKAGE" logs/tamper-logcat.txt 2>/dev/null || true)
displayed_release=$(grep -c "Displayed $PACKAGE" logs/logcat-before-tamper.txt 2>/dev/null || true)
self_kills=$(grep -c "Sending signal. PID: .* SIG: 9" logs/tamper-logcat.txt 2>/dev/null || true)
: "${displayed_tampered:=0}"
: "${displayed_release:=0}"
: "${self_kills:=0}"
tampered_pid=$(adb shell pidof "$PACKAGE" 2>/dev/null | tr -d '\r' || true)

if [ "$displayed_tampered" != "0" ]; then
  echo "::error::the re-signed APK drew a frame ($displayed_tampered): the tamper check did not stop it"
  grep "Displayed $PACKAGE" logs/tamper-logcat.txt || true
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
  grep -i "$PACKAGE" logs/tamper-activities.txt | head -n 5 || echo 'no activity of ours in the activity stack'
} | tee logs/tamper-verdict.txt

# Leave the shipped build installed, so anything that runs afterwards sees the
# real app rather than the throwaway-signed copy, and start the crash check from
# a log that does not contain the deliberate death of the tampered process.
adb uninstall "$PACKAGE" >/dev/null 2>&1 || true
adb install -r /tmp/quizspace-release.apk
adb logcat -c

echo "== crash check =="
adb logcat -d -v time > logs/logcat.txt 2>&1 || true
cat logs/logcat-before-tamper.txt logs/logcat.txt > logs/logcat-session.txt
if grep -q "Process: $PACKAGE" logs/logcat-session.txt; then
  echo "::error::the app crashed on the emulator"
  grep -B2 -A25 "Process: $PACKAGE" logs/logcat-session.txt
  exit 1
fi
echo "no crash in logcat"

# The tamper proof leaves the published release installed, and its versionCode is far above the
# debug build's (3009000 against 1). The drives that run after this script call `flutter drive`,
# which installs its own build and fails with INSTALL_FAILED_VERSION_DOWNGRADE on top of it. That
# is how run 49106504816 ended up testing an APK it had not built. Take the package off the device
# and say which versionCode was there, so the next install is the build under test.
before_code=$(adb shell dumpsys package "$PACKAGE" 2>/dev/null | sed -n 's/.*versionCode=\([0-9]*\).*/\1/p' | head -n1)
echo "installed versionCode before the post-proof uninstall: ${before_code:-none}" | tee logs/install-cleanup.txt
adb uninstall "$PACKAGE" >/dev/null 2>&1 || true
after_code=$(adb shell dumpsys package "$PACKAGE" 2>/dev/null | sed -n 's/.*versionCode=\([0-9]*\).*/\1/p' | head -n1)
echo "installed versionCode after the post-proof uninstall: ${after_code:-none}" | tee -a logs/install-cleanup.txt

if [ "$drives_ok" != "1" ]; then
  echo '::error::an integration drive failed; the tamper proof above still ran and its evidence is in logs/'
  exit 1
fi
