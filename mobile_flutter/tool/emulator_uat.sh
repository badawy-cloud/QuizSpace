#!/usr/bin/env bash
# The launch session for the "Android Emulator UAT" workflow.
#
# It installs the APK under test the way a person installs one, proves that a
# window of ours is actually in front of the user, photographs it, and then runs
# the three drives that cover launch, the secret-word board and a full quiz run.
#
# What changed and why. This used to launch the app with `monkey`, sleep 35
# seconds and check only `pidof`. A launcher screen passed that check (run
# 51585947299: `mCurrentFocus` was the Nexus launcher while the app had a pid),
# an "isn't responding" dialog passed it too, and the drive that followed then
# hung on an app nobody could see. Now the launch is explicit, the harness waits
# for our own focused window, closes system dialogs while it waits, and fails
# fast with logcat if the window never comes.
#
# The tamper proof used to live at the bottom of this file, behind every drive.
# It is its own job now (tool/tamper_proof.sh), so a drive that hangs can no
# longer cost it the evidence.

set -uo pipefail

serial="${ANDROID_SERIAL:-emulator-5554}"
package="${PACKAGE:-com.quizspace.badawy}"
apk="${UAT_APK_PATH:-build/app/outputs/flutter-apk/app-debug.apk}"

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

focused_window() {
  adb -s "$serial" shell dumpsys window 2>/dev/null | grep -E 'mCurrentFocus|mFocusedApp' || true
}

echo "== the emulator =="
adb -s "$serial" devices | tee logs/adb-devices.txt
adb -s "$serial" shell getprop ro.build.version.sdk | tee logs/emulator-api-level.txt
adb -s "$serial" shell getprop ro.build.version.release | tee logs/emulator-android-release.txt
adb -s "$serial" shell wm size | tee logs/emulator-screen-size.txt

echo "== the app under test opens =="
adb -s "$serial" logcat -c
# A snapshot-restored emulator can arrive with an app already installed.
# Installing over it with a lower versionCode fails with
# INSTALL_FAILED_VERSION_DOWNGRADE, and the drives then run against whatever
# binary was already on the device: a stale install must never decide a test
# result. Remove it first, then install the bytes this run is about.
adb -s "$serial" uninstall "$package" >/dev/null 2>&1 || true
echo "installing $apk" | tee logs/apk-under-test.txt
sha256sum "$apk" | tee -a logs/apk-under-test.txt
adb -s "$serial" install -r "$apk" | tee -a logs/apk-under-test.txt

# An explicit launch, then wait for our window to be the one in front. The
# launcher, a "not responding" dialog or a crash screen is not the app, and a
# check that cannot tell them apart is not a check.
dismiss_dialogs
if ! adb -s "$serial" shell am start -W -n "$package/.MainActivity" > logs/cold-launch.txt 2>&1; then
  echo "the explicit launch failed; falling back to the launcher entry" | tee -a logs/cold-launch.txt
  adb -s "$serial" shell monkey -p "$package" -c android.intent.category.LAUNCHER 1 >> logs/cold-launch.txt 2>&1 || true
fi
launch_ok=0
for _ in $(seq 1 30); do
  sleep 2
  dismiss_dialogs
  if focused_window | grep -q "$package"; then launch_ok=1; break; fi
done
focused_window | tee logs/cold-launch-window.txt
shoot 00-cold-launch
if [ "$launch_ok" != "1" ]; then
  echo "::error::$package never came to the foreground after the launch"
  cat logs/cold-launch.txt
  adb -s "$serial" logcat -d -v time | tail -n 200
  exit 1
fi
app_pid=$(adb -s "$serial" shell pidof "$package" | tr -d '\r')
echo "${app_pid:-none}" | tee logs/app-pid.txt
echo "the app is in front: $(head -n1 logs/cold-launch-window.txt)"

drives_failed=''
if [ "${LAUNCH_ONLY:-0}" != "1" ]; then
  echo "== the drives =="
  # Each drive is its own process with its own ceiling, so one hanging drive
  # cannot hide the next one's evidence. The session's results are summarised at
  # the end and any failure fails the job.
  for target in \
    integration_test/app_uat_test.dart \
    integration_test/secret_word_flow_test.dart \
    integration_test/quiz_flow_test.dart
  do
    name=$(basename "$target" .dart)
    DRIVE_TARGET="$target" DRIVE_NAME="$name" DRIVE_TIMEOUT_SECONDS="${DRIVE_TIMEOUT_SECONDS:-600}" \
      bash tool/run_drive.sh || drives_failed="$drives_failed $name"
  done

  # The in-app sign-up drive, only when an address was supplied: this writes a
  # real account, so a run nobody asked for must not do it.
  if [ -n "${UAT_SIGNUP_EMAIL:-}" ]; then
    DRIVE_TARGET=integration_test/signup_uat_test.dart DRIVE_NAME=signup DRIVE_TIMEOUT_SECONDS="${DRIVE_TIMEOUT_SECONDS:-600}" \
      bash tool/run_drive.sh || drives_failed="$drives_failed signup"
  fi
else
  # LAUNCH_ONLY: this job is the launch proof and nothing else. The three drives
  # that used to run here are matrix jobs now, each on its own emulator, because
  # the second and third could not start after the first one ended (run
  # 51821353575, "The log reader stopped unexpectedly").
  echo "== the drives run in their own jobs (LAUNCH_ONLY=1) =="
fi

echo "== crash check =="
adb -s "$serial" logcat -d -v time > logs/logcat.txt 2>&1 || true
if grep -q "Process: $package" logs/logcat.txt; then
  echo "::error::the app crashed on the emulator"
  grep -B2 -A25 "Process: $package" logs/logcat.txt
  exit 1
fi
echo "no crash in logcat"

if [ -n "$drives_failed" ]; then
  echo "::error::failed drives:$drives_failed"
  exit 1
fi
echo "launch session: the app opened, held the foreground, and every drive passed"
