#!/usr/bin/env bash
# The two gates a Shorebird base has to pass before anything reaches a phone,
# in one script, on the emulator workflow's device.
#
# Gate 1, the upgrade: the newest APK people already have is installed, signed
# in with the QA account, and then the Shorebird base is installed over it. The
# base must keep the same package and signing certificate, carry a higher
# versionCode, and come up still signed in with the same data. A fresh install
# proves nothing about this, which is why it is never the test.
#
# Gate 2, the patch: the base is installed fresh on the staging track, the
# first launch downloads the patch and must still run the old code, and the
# next cold launch must run the new code. The marker is a line the patch commit
# prints at startup, so "old code" and "new code" are read from logcat rather
# than guessed from a screen.
#
# Every step writes a screenshot and a UI dump under build/shorebird-gate/, and
# the run fails at the first gate that does not hold. Nothing here is allowed
# to pass because the app merely opened.

set -euo pipefail

cd "$(dirname "$0")/.."

PKG=com.quizspace.badawy
OUT=build/shorebird-gate
MARKER="${MARKER:-QS_GATE_MARKER_V2}"

: "${PREVIOUS_APK:?the APK people already have}"
: "${BASE_APK:?the Shorebird base APK}"
: "${RELEASE_VERSION:?the Shorebird release version, for example 3.4.4+3003001}"
: "${KEYSTORE:?path to the keystore}"
: "${KEYSTORE_PASSWORD:?keystore password}"
: "${KEY_ALIAS:?key alias}"
: "${QA_EMAIL:?QA account email}"
: "${QA_PASSWORD:?QA account password}"

mkdir -p "$OUT"

shoot() {
  adb exec-out screencap -p > "$OUT/$1.png"
  echo "$1: $(stat -c%s "$OUT/$1.png") bytes, md5 $(md5sum "$OUT/$1.png" | cut -d' ' -f1)"
}

dump() {
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
  adb shell cat /sdcard/ui.xml > "$OUT/$1.xml" 2>/dev/null || true
  redact "$OUT/$1.xml"
  echo "ui dump $1: $(stat -c%s "$OUT/$1.xml" 2>/dev/null || echo 0) bytes"
}

# A UI dump of a filled sign-in form is a copy of the QA account's password, and
# these dumps are uploaded as artifacts. Every EditText's text is replaced with a
# masked prefix and a length before the file is stored, so the artifact still
# shows whether a field was filled and how long the value was, and never what it
# was. Labels stay intact: they are what the taps are aimed at.
redact() {
  python3 tool/redact_fields.py "$1"
}

exists() { python3 tool/ui_node.py --exists "$OUT/$1.xml" "$2"; }

tap_text() {
  local xy
  xy=$(python3 tool/ui_node.py "$OUT/$1.xml" "$2")
  if [ "$xy" = "MISSING" ]; then echo "::error::no '$2' on screen ($1)"; return 1; fi
  adb shell input tap $xy
}

# The keyboard moves the layout, so a tap target measured before it opened lands
# somewhere else. Every type is followed by closing it and re-measuring.
close_keyboard() {
  if adb shell dumpsys input_method 2>/dev/null | grep -q 'mInputShown=true'; then
    adb shell input keyevent 4 >/dev/null 2>&1 || true
    sleep 2
  fi
}

# adb shell re-parses what it is given on the device, so a password with a $ or
# a ; in it turns into a command name and the device answers "inaccessible or
# not found". Quote the value for the device's own shell, not just for ours.
type_text() {
  local value="$1"
  local escaped
  escaped=$(printf '%s' "$value" | sed "s/'/'\\''/g")
  adb shell "input text '$escaped'"
}

tap_field() {
  local xy
  xy=$(python3 tool/ui_node.py --class EditText --index "$2" "$OUT/$1.xml")
  if [ "$xy" = "MISSING" ]; then echo "::error::text field $2 missing ($1)"; return 1; fi
  adb shell input tap $xy
}

# A cold emulator ANRs its own launcher while the system is still settling, and
# that dialog sits over everything and eats the taps. Clear it before touching
# the screen, and say so when it happened.
dismiss_system_dialogs() {
  adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
  adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null 2>&1 || true
}

launch() {
  dismiss_system_dialogs
  adb shell am force-stop "$PKG" >/dev/null 2>&1 || true
  # am start, not monkey: it names the activity, so a missing or renamed entry
  # point is an error in the log instead of a launcher that quietly does nothing.
  adb shell am start -W -n "$PKG/com.quizspace.badawy.MainActivity" >/dev/null 2>&1 \
    || adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
}

# Whether the accessibility tree shows the app at all. Flutter only builds its
# semantics tree when something asks for it, so an empty dump is a fact about
# the harness, not about the app, and it has to be visible in the log.
app_nodes() { grep -c "package=\"$PKG\"" "$OUT/$1.xml" 2>/dev/null || true; }

package_facts() {
  adb shell dumpsys package "$PKG" | grep -E 'versionCode=|versionName=|firstInstallTime=|lastUpdateTime=|signatures=' | sort -u
}

fail() { echo "::error::$1"; exit 1; }

echo "== the device =="
adb devices
adb shell getprop ro.build.version.sdk
# Let the system settle after boot before the first install: on a cold runner
# the launcher itself ANRs, and that dialog lands on top of whatever is running.
sleep 15
dismiss_system_dialogs

echo "== gate 1: install what people have, sign in, upgrade over it =="
adb uninstall "$PKG" >/dev/null 2>&1 || true
adb install -r "$PREVIOUS_APK" >/dev/null
# The app asks for notification permission once, right after the first
# successful sign-in, and that native dialog lands on top of the home screen.
# Granting it up front keeps the screen the app's own.
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
before=$(package_facts)
echo "$before" | tee "$OUT/package-before.txt"

launch
sleep 25
shoot gate1-01-launch
dump gate1-01
echo "app nodes visible to uiautomator: $(app_nodes gate1-01)"
if [ "${GATE_STOP_AFTER_LAUNCH:-0}" = "1" ]; then
  echo "stopping after the first launch, as asked"
  exit 0
fi

# The app opens on the guest screen, whose button reads "إنشاء حساب مجاني أو
# تسجيل الدخول", and the form lives behind it. Which dump the fields are read
# from depends on that, so it is carried in a variable instead of assuming the
# first screen.
auth=gate1-01
if [ "$(exists gate1-01 'البريد الإلكتروني')" = "MISSING" ]; then
  tap_text gate1-01 'تسجيل الدخول' || true
  sleep 6
  shoot gate1-02-auth
  dump gate1-02
  auth=gate1-02
fi
echo "form dump: $auth, first field at: $(python3 tool/ui_node.py --class EditText --index 0 "$OUT/$auth.xml")"

tap_field "$auth" 0
type_text "$QA_EMAIL"
close_keyboard
dump gate1-03a
tap_field gate1-03a 1
type_text "$QA_PASSWORD"
close_keyboard
dump gate1-03-filled
submit=$(python3 tool/ui_node.py --button "$OUT/gate1-03-filled.xml" 'تسجيل الدخول')
if [ "$submit" = "MISSING" ]; then submit=$(python3 tool/ui_node.py --button "$OUT/gate1-03-filled.xml" 'دخول'); fi
if [ "$submit" = "MISSING" ]; then
  echo "labels on the filled form: $(grep -o 'content-desc=\"[^\"]*\"' "$OUT/gate1-03-filled.xml" | sort -u | tr '\n' ' ')"
  fail "no sign-in button on the filled form"
fi
adb logcat -c
adb shell input tap $submit
sleep 8
shoot gate1-03b-after-submit
dump gate1-03b
adb logcat -d > "$OUT/logcat-signin.txt" || true
sleep 14
# A permission dialog from the system is not the app: clear it and look again
# rather than failing the gate on a screen that belongs to Android.
if grep -q 'com.google.android.permissioncontroller' "$OUT/gate1-04.xml" 2>/dev/null; then
  dump gate1-04-perm
  for label in 'السماح' 'Allow' 'أثناء استخدام التطبيق' 'While using the app'; do
    if [ "$(python3 tool/ui_node.py "$OUT/gate1-04-perm.xml" "$label")" != "MISSING" ]; then
      tap_text gate1-04-perm "$label" || true
      sleep 3
      break
    fi
  done
fi
shoot gate1-04-signed-in
dump gate1-04
[ "$(exists gate1-04 'الرئيسية')" = "FOUND" ] || fail "the shipped APK did not reach the home screen after signing in, so the upgrade gate has nothing to compare"

echo "== the upgrade itself =="
adb install -r "$BASE_APK"
after=$(package_facts)
echo "$after" | tee "$OUT/package-after.txt"

first_before=$(echo "$before" | sed -n 's/^ *firstInstallTime=//p' | head -1)
first_after=$(echo "$after" | sed -n 's/^ *firstInstallTime=//p' | head -1)
sig_before=$(echo "$before" | sed -n 's/^ *signatures=//p' | head -1)
sig_after=$(echo "$after" | sed -n 's/^ *signatures=//p' | head -1)
code_before=$(echo "$before" | sed -n 's/^ *versionCode=\([0-9]*\).*/\1/p' | head -1)
code_after=$(echo "$after" | sed -n 's/^ *versionCode=\([0-9]*\).*/\1/p' | head -1)

echo "versionCode $code_before -> $code_after"
[ -n "$code_after" ] && [ -n "$code_before" ] || fail "could not read a versionCode before or after the upgrade"
[ "$code_after" -gt "$code_before" ] || fail "the base does not carry a higher versionCode ($code_before -> $code_after)"
[ "$first_before" = "$first_after" ] || fail "firstInstallTime changed ($first_before -> $first_after): that is a reinstall, not an upgrade"
[ "$sig_before" = "$sig_after" ] || fail "the signing certificate changed across the upgrade"
echo "same package, same certificate, higher versionCode, not reinstalled"

launch
sleep 20
shoot gate1-05-after-upgrade
dump gate1-05
[ "$(exists gate1-05 'الرئيسية')" = "FOUND" ] || fail "the app did not come up signed in after the upgrade: the session did not survive"
[ "$(exists gate1-05 'البريد الإلكتروني')" = "MISSING" ] || fail "the app asked for the password again after the upgrade"
echo "gate 1 passed: upgraded in place, still signed in"

echo "== gate 2: the staging patch, old code then new =="
adb uninstall "$PKG" >/dev/null 2>&1 || true
adb logcat -c
# preview uninstalls and installs the release itself, and puts the device on the
# track; it is signed with the deployment keystore, or the app's own certificate
# check would refuse to start.
timeout 300 shorebird preview \
  --platform android \
  --release-version "$RELEASE_VERSION" \
  --track "${TRACK:-staging}" \
  -d emulator-5554 \
  --ks "$KEYSTORE" \
  --ks-pass "pass:$KEYSTORE_PASSWORD" \
  --ks-key-alias "$KEY_ALIAS" > "$OUT/preview.log" 2>&1 || true
tail -20 "$OUT/preview.log" || true

sleep 25
shoot gate2-01-first-launch
dump gate2-01
adb logcat -d > "$OUT/logcat-first.txt" || true
first=$(grep -c "$MARKER" "$OUT/logcat-first.txt" || true)
echo "marker on the launch that downloaded the patch: $first (must be 0)"

launch
sleep 25
shoot gate2-02-second-launch
dump gate2-02
adb logcat -d > "$OUT/logcat-second.txt" || true
second=$(grep -c "$MARKER" "$OUT/logcat-second.txt" || true)
echo "marker on the next cold launch: $second (must be above 0)"

[ "$first" = "0" ] || fail "the launch that downloaded the patch already ran the patched code, so the patch was not applied on the next launch as promised"
[ "$second" -gt 0 ] || fail "the next cold launch did not run the patched code: the patch did not apply"
echo "gate 2 passed: old code while downloading, new code on the next cold launch"
echo "both gates passed"
