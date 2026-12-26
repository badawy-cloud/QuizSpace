#!/usr/bin/env bash
# One drive, one emulator, one ceiling.
#
# The workflow runs this inside reactivecircus/android-emulator-runner, so the
# device is already booted and `adb` is pointed at it. What it adds on top of a
# bare `flutter drive`:
#
#   * the frame sampler (tool/device_frames.sh), which photographs the screens
#     the drive announces, and nothing else;
#   * a hard timeout, so a drive whose app process dies early costs its own
#     minutes instead of the whole job's budget. The driver has no timeout of
#     its own: when the app's VM service disappears it waits for it forever
#     ("ext.flutter.remote: Service has disappeared"), which is how run
#     51090146045 spent 40 minutes and reported nothing;
#   * on failure, logcat, the focused window and a photograph of whatever is on
#     screen, because the reason a drive hung is almost never in the drive log;
#   * a window trace for the whole drive, so "the app never came to the front"
#     is visible in the artifact instead of being guessed at.
#
# It deliberately does NOT pass --use-application-binary: an integration_test
# drive builds the target that registers the driver extension, and pointing it
# at an app APK leaves it waiting for a VM service that APK cannot expose (run
# 49103628410, 28 minutes on the step).

set -uo pipefail

target="${DRIVE_TARGET:?DRIVE_TARGET is not set}"
name="${DRIVE_NAME:-$(basename "$target" .dart)}"
timeout_seconds="${DRIVE_TIMEOUT_SECONDS:-1500}"
package="${PACKAGE:-com.quizspace.badawy}"
serial="${ANDROID_SERIAL:-emulator-5554}"

cd "$(dirname "$0")/.." || exit 1
mkdir -p logs build/uat-screenshots

dismiss_dialogs() {
  adb -s "$serial" shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null 2>&1 || true
}

focused_window() {
  adb -s "$serial" shell dumpsys window 2>/dev/null | grep -E 'mCurrentFocus|mFocusedApp' || true
}

# The runner masks anything that matches a registered secret, and these are the
# two that travel through this script. Registered before anything runs, so no
# later line, no flutter output and no failure dump can print them.
[ -n "${UAT_PASSWORD:-}" ] && echo "::add-mask::$UAT_PASSWORD"
[ -n "${UAT_ADMIN_PASSWORD:-}" ] && echo "::add-mask::$UAT_ADMIN_PASSWORD"
[ -n "${UAT_SIGNUP_PASSWORD:-}" ] && echo "::add-mask::$UAT_SIGNUP_PASSWORD"

echo "== drive $name =="
echo "target: $target"
echo "ceiling: ${timeout_seconds}s"
adb -s "$serial" devices | tee "logs/device-$name.txt"
adb -s "$serial" shell getprop ro.build.version.sdk >> "logs/device-$name.txt" 2>&1 || true

# A dialog left over from the previous session ("isn't responding", "System UI
# isn't responding") sits on top of the app and swallows every tap the drive
# makes. Close them before the drive starts, not after it fails.
dismiss_dialogs
adb -s "$serial" shell am force-stop "$package" >/dev/null 2>&1 || true
focused_window | tee "logs/focus-before-$name.txt"

# The window trace: every five seconds, which window the system says is in front.
(
  while :; do
    printf '%s %s\n' "$(date +%H:%M:%S)" "$(focused_window | tr '\n' ' ')" >> "logs/focus-$name.log"
    sleep 5
  done
) &
focus_pid=$!

bash tool/device_frames.sh start "$name"

# The system save dialog is not in the Flutter tree, so the cosmo-save drive
# cannot press it and cannot see it. This answers it from the host: it waits for
# DocumentsUI to come to the front, taps its save button, and then lists what
# actually landed in Downloads. That listing is the proof the file is the
# member's, not the app's.
cosmo_save_pid=""
if [ "$name" = "cosmo-save" ]; then
  (
    proof="logs/cosmo-save-proof.txt"
    : > "$proof"
    echo "waiting for the system save dialog" >> "$proof"
    # Wait for the picker's own window to be in front. The activity record
    # shows the intent a second or two before the dialog paints, and an earlier
    # version of this read that as "the dialog is up", then found no button and
    # gave up while the dialog was still appearing.
    seen=0
    for _ in $(seq 1 60); do
      front=$(adb -s "$serial" shell dumpsys window 2>/dev/null | grep -m1 'mCurrentFocus')
      if printf '%s' "$front" | grep -qi 'documentsui'; then
        seen=1
        echo "dialog: $front" >> "$proof"
        break
      fi
      sleep 2
    done
    if [ "$seen" = "1" ]; then
      # The picker is a system window, not a Flutter one: its tree comes from
      # uiautomator, and the button is pressed by the bounds that tree reports.
      for attempt in $(seq 1 12); do
        adb -s "$serial" shell uiautomator dump /sdcard/qs-ui.xml >/dev/null 2>&1 || true
        adb -s "$serial" shell cat /sdcard/qs-ui.xml > "logs/cosmo-save-ui.xml" 2>/dev/null || true
        bounds=$(tr '>' '\n' < "logs/cosmo-save-ui.xml" 2>/dev/null \
          | grep -iE 'text="(SAVE|Save|حفظ)"' \
          | grep -oE 'bounds="\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]"' \
          | head -1)
        if [ -n "$bounds" ]; then
          xy=$(printf '%s' "$bounds" | tr -d 'bounds="[]' \
            | awk -F, '{printf "%d %d", ($1+$3)/2, ($2+$4)/2}')
          echo "save button: $bounds -> tap $xy" >> "$proof"
          adb -s "$serial" shell input tap $xy >> "$proof" 2>&1 || true
          sleep 5
          break
        fi
        echo "no save button yet (attempt $attempt)" >> "$proof"
        sleep 2
      done
      adb -s "$serial" shell ls -l /sdcard/Download >> "$proof" 2>&1 || true
      adb -s "$serial" shell ls -l /sdcard/Documents >> "$proof" 2>&1 || true
    else
      echo "no system save dialog came to the front" >> "$proof"
    fi
  ) &
  cosmo_save_pid=$!
fi

timeout --signal=TERM --kill-after=120s "$timeout_seconds" \
  flutter drive \
    --driver=integration_test/integration_test_driver.dart \
    --target="$target" \
    -d "$serial" \
    --dart-define=SUPABASE_URL="${SUPABASE_URL:-}" \
    --dart-define=SUPABASE_ANON_KEY="${SUPABASE_ANON_KEY:-}" \
    --dart-define=AI_WORKER_URL="${AI_WORKER_URL:-}" \
    --dart-define=GOOGLE_SERVER_CLIENT_ID="${GOOGLE_SERVER_CLIENT_ID:-}" \
    --dart-define=UAT_EMAIL="${UAT_EMAIL:-}" \
    --dart-define=UAT_PASSWORD="${UAT_PASSWORD:-}" \
    --dart-define=UAT_ADMIN_EMAIL="${UAT_ADMIN_EMAIL:-}" \
    --dart-define=UAT_ADMIN_PASSWORD="${UAT_ADMIN_PASSWORD:-}" \
    --dart-define=UAT_SIGNUP_EMAIL="${UAT_SIGNUP_EMAIL:-}" \
    --dart-define=UAT_SIGNUP_PASSWORD="${UAT_SIGNUP_PASSWORD:-}" \
    --dart-define=SECRET_WORD_REFERENCE_LAYOUT="${SECRET_WORD_REFERENCE_LAYOUT:-false}" \
    --dart-define=UAT_DISABLE_AUTO_ICON=true \
    --dart-define=UAT_ADMIN_KEY_EDIT="${UAT_ADMIN_KEY_EDIT:-0}" \
    --dart-define=UAT_ADMIN_DELETE_TITLE="${UAT_ADMIN_DELETE_TITLE:-}" \
    --dart-define=UAT_ADMIN_SAVE_TITLE="${UAT_ADMIN_SAVE_TITLE:-}" \
    --dart-define=UAT_ADMIN_SAVE_NEW_TITLE="${UAT_ADMIN_SAVE_NEW_TITLE:-}" \
    --dart-define=UAT_SEND_FEEDBACK="$([ "${UAT_SEND_FEEDBACK:-0}" = "1" ] && echo true || echo false)" \
  2>&1 | tee "logs/drive-$name.log"
code=${PIPESTATUS[0]}

kill "$focus_pid" 2>/dev/null || true
[ -n "${cosmo_save_pid:-}" ] && kill "$cosmo_save_pid" 2>/dev/null
bash tool/device_frames.sh stop "$name"
focused_window | tee "logs/focus-after-$name.txt"

if grep -q "$package" "logs/focus-$name.log" 2>/dev/null; then
  echo "a window of $package held the foreground during the drive"
else
  echo "::warning::$package never held the foreground during the drive: see logs/focus-$name.log"
fi

if [ "$code" -ne 0 ]; then
  echo "::error::the $name drive exited $code"
  adb -s "$serial" logcat -d -v time > "logs/logcat-$name.txt" 2>&1 || true
  dismiss_dialogs
  adb -s "$serial" exec-out screencap -p > "logs/failure-$name.png" 2>/dev/null || true
  adb -s "$serial" shell dumpsys activity activities > "logs/activities-$name.txt" 2>&1 || true
  echo "== the last 80 lines of the drive log =="
  tail -n 80 "logs/drive-$name.log" || true
  echo "== the last 120 lines of logcat =="
  tail -n 120 "logs/logcat-$name.txt" || true
fi

exit "$code"
