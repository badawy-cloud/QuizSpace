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
# next cold launch must run the new code. "New code" is read from logcat, two
# ways, and either one is enough: a marker line that only a build cut from a
# marker ref prints, or, for any patch at all, the updater's own record that it
# verified that patch's signature and loaded that patch's snapshot. The second
# is the one a normal patch can prove; requiring the marker alone made gate 2
# fail by construction for every patch not cut for it.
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

# The patch the engine says it loaded, in its own words: it verifies the
# signature, then names the snapshot it is running from. Prints the patch
# number, or nothing when the log shows no loaded patch. Always exits 0 so the
# caller can read it as a value instead of tripping set -e.
active_patch() {
  local log="$1" path_num checked
  path_num=$(grep -oE 'active path: .*/patches/[0-9]+/dlc\.vmcode' "$log" 2>/dev/null \
    | sed -E 's#.*patches/([0-9]+)/.*#\1#' | head -1 || true)
  [ -n "$path_num" ] || return 0
  grep -q 'Patch signature is valid' "$log" 2>/dev/null || return 0
  checked=$(grep -oE 'Patch \{ number: [0-9]+' "$log" 2>/dev/null \
    | grep -oE '[0-9]+' | head -1 || true)
  # When the log also carries the number the check handed this release, the two
  # must be the same patch: a snapshot from another patch proves nothing here.
  if [ -n "$checked" ] && [ "$checked" != "$path_num" ]; then return 0; fi
  echo "$path_num"
}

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

# == the security cards, one action at a time ===============================
# A member reported the four cards above account deletion as buttons that sit
# there and do nothing. All four go to the account-security function, and the
# cards only render once register_session answered (otherwise the block is one
# «لسه بتتفعّل» message), so the answer exists only on a device. This walks to
# the cards, taps one action at a time, and records what the screen says after
# each tap. It records, it does not judge: a failure is an Arabic sentence in a
# TextView, and that sentence is the evidence.
#
# Two actions are deliberately left alone: «تسجيل الخروج من كل الأجهزة التانية»
# signs the account out of every other device, and «جدولة حذف حسابي» schedules a
# real deletion. The walk opens the deletion form and backs out of it instead.

screen_text() {
  # The app labels most of its own controls with content-desc, not text, so a
  # report built from text= alone comes back empty on a screen that is full.
  { grep -o 'text="[^"]*"' "$OUT/$1.xml" 2>/dev/null | sed 's/text="//;s/"$//'
    grep -o 'content-desc="[^"]*"' "$OUT/$1.xml" 2>/dev/null | sed 's/content-desc="//;s/"$//'
  } | grep -v '^$' | sort -u | tr '\n' '|'
}

scroll_to_label() {
  local label="$1" tries="${2:-8}" i=0
  while [ "$i" -lt "$tries" ]; do
    if [ "$(exists "sec-scroll-$i" "$label")" = "FOUND" ]; then return 0; fi
    adb shell input swipe 540 1750 540 650 260 >/dev/null 2>&1 || true
    sleep 2
    dump "sec-scroll-$i"
    i=$((i + 1))
  done
  return 1
}

tap_and_record() {
  local step="$1" label="$2" wait_s="${3:-12}"
  dump "sec-$step-before"
  if [ "$(exists "sec-$step-before" "$label")" = "MISSING" ]; then
    echo "security $step: '$label' is not on screen; nothing tapped"
    return 0
  fi
  shoot "sec-$step-before"
  tap_text "sec-$step-before" "$label" || return 0
  sleep "$wait_s"
  shoot "sec-$step-after"
  dump "sec-$step-after"
  echo "security $step after '$label': $(screen_text "sec-$step-after")"
}

open_settings() {
  # One step at a time, and back to the home screen between attempts: the old
  # loop tapped every menu it could find in a row, so each tap undid the one
  # before it and the walk always ended up on the home screen.
  local i step
  for i in 1 2 3; do
    dump sec-nav-$i
    # Already there?
    if [ "$(exists sec-nav-$i 'الإعدادات')" = "FOUND" ]; then
      tap_text sec-nav-$i 'الإعدادات' || true
      sleep 5
      return 0
    fi
    # The profile card names its own settings row; the nav bar names the tab.
    step=''
    for label in 'حسابك وإعداداته' 'حسابي' 'الملف الشخصي' 'فتح القائمة' 'القائمة'; do
      if [ "$(exists sec-nav-$i "$label")" = "FOUND" ]; then step="$label"; break; fi
    done
    [ -n "$step" ] || break
    echo "security nav: tapping '$step' (attempt $i)"
    # A merged Flutter card answers at its bottom edge, not its centre: the
    # settings row is the last line of the profile card.
    xy=$(python3 tool/ui_node.py --bottom "$OUT/sec-nav-$i.xml" "$step" 2>/dev/null || echo MISSING)
    if [ "$xy" = "MISSING" ]; then
      tap_text sec-nav-$i "$step" || true
    else
      adb shell input tap $xy
    fi
    sleep 5
  done
  # The settings row lives at the bottom of the profile page, below the badge
  # rail, so on a phone it is off-screen: scroll and look, rather than tapping
  # whatever merged card happens to be under the finger.
  for i in 1 2 3 4 5 6; do
    dump sec-nav-scroll-$i
    # A badge sheet from an earlier tap can be sitting over the page, and it
    # swallows both the scroll and every tap: close it first.
    for closer in 'إغلاق' 'فهمت، هكسبها' 'تم'; do
      if [ "$(exists sec-nav-scroll-$i "$closer")" = "FOUND" ]; then
        echo "security nav: closing a sheet with '$closer' (attempt $i)"
        tap_text sec-nav-scroll-$i "$closer" || true
        sleep 3
        dump sec-nav-scroll-$i
        break
      fi
    done
    # The page this walk wants is titled «الأمان والحساب»; it has no
    # «الإعدادات» label on it, so looking only for that left the walk scrolling
    # a page it was already standing on.
    if [ "$(exists sec-nav-scroll-$i 'الأمان والحساب')" = "FOUND" ]; then
      echo "security nav: the security page is open (attempt $i)"
      dump sec-02-settings
      return 0
    fi
    if [ "$(exists sec-nav-scroll-$i 'الإعدادات')" = "FOUND" ]; then
      tap_text sec-nav-scroll-$i 'الإعدادات' || true
      sleep 5
      dump sec-02-settings
      if [ "$(exists sec-02-settings 'الأمان والحساب')" = "FOUND" ] \
         || [ "$(exists sec-02-settings 'لسه بتتفعّل')" = "FOUND" ] \
         || [ "$(exists sec-02-settings 'الخصوصية')" = "FOUND" ]; then
        return 0
      fi
      # A badge sheet can open over the page; close it and keep looking.
      if [ "$(exists sec-02-settings 'إغلاق')" = "FOUND" ]; then
        tap_text sec-02-settings 'إغلاق' || true
        sleep 2
      fi
    fi
    adb shell input swipe 540 1700 540 700 300 >/dev/null 2>&1 || true
    sleep 2
  done
  dump sec-nav
  if [ "$(exists sec-nav 'الأمان والحساب')" = "FOUND" ]; then
    echo "security nav: the security page is open (after the scroll loop)"
    cp "$OUT/sec-nav.xml" "$OUT/sec-02-settings.xml" 2>/dev/null || true
    return 0
  fi
  echo "security: «الإعدادات» was never reachable; the screen shows: $(screen_text sec-nav)"
  return 1
}

# The app is on its home screen here, and dismiss_system_dialogs sends BACK,
# which from home leaves the app for the launcher: the first run of this walk
# recorded exactly that, «الإعدادات» never reachable with Chrome|Gmail|... on
# screen. Relaunch the app and start the walk from inside it.
launch
sleep 15
# An update card can be sitting over the app the moment it opens («تحديث جديد
# متاح»), and it swallows every tap behind it. Put it away without updating:
# the walk is about the security cards, not about the update flow.
for i in 1 2 3; do
  dump sec-update-$i
  if [ "$(exists sec-update-$i 'لاحقاً')" = "FOUND" ]; then
    tap_text sec-update-$i 'لاحقاً' || true
    sleep 3
  else
    break
  fi
done
# A pending change was on that page when the walk first reached it («تعديلات غير
# محفوظة» / «تغيير واحد مستني المراجعة»). Record what مراجعة does with it: that
# is the only control on the page that has shown a sign of reaching the server.
pending_review() {
  dump sec-00-pending
  if [ "$(exists sec-00-pending 'تعديلات غير محفوظة')" != "FOUND" ]; then
    echo "security 0: no pending change on the page when the walk arrived"
    return 0
  fi
  # What this is: the accent-colour preview. It is local, it survives
  # navigation, and «مراجعة» opens a save sheet that is client-side - it does
  # not reach account-security. Opening it once put a sheet over the page and
  # cost a whole run, so this records the fact and then throws the change away.
  echo "security 0: a local pending change was on the page (theme preview): $(screen_text sec-00-pending)"
  tap_text sec-00-pending 'تجاهل' || true
  sleep 4
  dump sec-00-cleared
  if [ "$(exists sec-00-cleared 'تعديلات غير محفوظة')" = "FOUND" ]; then
    # «تجاهل» can itself ask for confirmation; back out of whatever it opened.
    for closer in 'رجوع من غير حفظ' 'إغلاق' 'تجاهل' 'تم'; do
      if [ "$(exists sec-00-cleared "$closer")" = "FOUND" ]; then
        tap_text sec-00-cleared "$closer" || true
        sleep 3
        dump sec-00-cleared
      fi
    done
  fi
  echo "security 0: after clearing: $(screen_text sec-00-cleared)"
}

# What this walk can and cannot prove, written down so nobody repeats it:
# account-security answers 401 session_revoked to a bare token. It needs the
# device register_session handshake the app performs at launch, so a curl can
# never answer these four questions - only a device can.
if open_settings; then
  shoot sec-02-settings
  dump sec-02-settings
  pending_review
  if [ "$(exists sec-02-settings 'لسه بتتفعّل')" = "FOUND" ]; then
    echo "security: the cards are replaced by the «لسه بتتفعّل» message, so register_session or sessions() failed before any button existed"
  else
    scroll_to_label 'الأمان والحساب' 6 || echo "security: «الأمان والحساب» never came on screen; showing: $(screen_text sec-scroll-0)"
    shoot sec-03-security
    dump sec-03-security

    # 1. Two-step verification. The card carries the real control, so this is a
    #    reachability check: the button is below the security header and Flutter
    #    only puts on-screen nodes in the accessibility tree, which is why a dump
    #    taken too early shows the card's text and none of its buttons.
    if scroll_to_label 'تفعيل التحقق بخطوتين' 8; then
      tap_and_record 1 'تفعيل التحقق بخطوتين'
    elif [ "$(exists sec-03-security 'إيقاف التحقق بخطوتين')" = "FOUND" ]; then
      echo "security 1: 2FA is already on - «إيقاف التحقق بخطوتين» is on the card, so there is nothing to enrol"
    else
      echo "security 1: could not reach «تفعيل التحقق بخطوتين» after 8 scrolls; this is a reachability miss, not a missing control; showing: $(screen_text sec-03-security)"
    fi

    # 2. Drive backup. Two states, two labels: not connected offers «اربط Google
    #    Drive», which leaves the app for Google consent and is recorded without
    #    tapping; connected offers «احفظ نسخة الآن», which is the one to tap.
    if scroll_to_label 'احفظ نسخة الآن' 6; then
      tap_and_record 2 'احفظ نسخة الآن' 20
    elif [ "$(exists sec-03-security 'اربط Google Drive')" = "FOUND" ]; then
      echo "security 2: Drive is not connected - «اربط Google Drive» is on the card and was not tapped (it leaves the app for Google consent)"
    else
      echo "security 2: neither «احفظ نسخة الآن» nor «اربط Google Drive» came on screen after 6 scrolls; showing: $(screen_text sec-03-security)"
    fi

    # 3. Device sessions: the list itself is proof that sessions() answered.
    if scroll_to_label 'الأجهزة والجلسات النشطة' 4; then
      shoot sec-04-sessions
      dump sec-04-sessions
      echo "security 3 sessions card: $(screen_text sec-04-sessions)"
      echo "security 3: the revoke button was not tapped (it signs the account out everywhere else)"
    else
      echo "security 3: the sessions card never came on screen"
    fi

    # 4. Account deletion: open the form, never schedule.
    if scroll_to_label 'طلب حذف الحساب' 4; then
      tap_and_record 4 'طلب حذف الحساب'
      # The sheet names its own two buttons: «جدولة حذف حسابي» to schedule and
      # «تراجع — خلي حسابي» to back out. Asking for a typed email field instead
      # reported a sheet that had opened as one that never did.
      if [ "$(exists sec-4-after 'جدولة حذف حسابي')" = "FOUND" ]; then
        echo "security 4: the confirm sheet opened"
        if tap_text sec-4-after 'تراجع — خلي حسابي'; then
          sleep 2
          dump sec-5-back
          echo "security 4: backed out without scheduling"
        else
          echo "security 4: could not find «تراجع — خلي حسابي»; the sheet was left open and nothing was scheduled"
        fi
      elif [ "$(exists sec-4-after 'للتأكيد اكتب بريد حسابك')" = "FOUND" ]; then
        echo "security 4: the typed-confirmation form opened; not filled, so nothing was scheduled"
      else
        echo "security 4: the confirm sheet did NOT open after tapping «طلب حذف الحساب»; showing: $(screen_text sec-4-after)"
      fi
    else
      echo "security 4: no «طلب حذف الحساب» on screen"
    fi
  fi
  shoot sec-99-final
  echo "== security walk done: sec-*.xml and sec-*.png in $OUT =="
fi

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
first_marker=$(grep -c "$MARKER" "$OUT/logcat-first.txt" || true)
first_patch=$(active_patch "$OUT/logcat-first.txt")
echo "marker on the launch that downloaded the patch: $first_marker (must be 0)"
echo "patch loaded on the launch that downloaded the patch: ${first_patch:-none} (must be none)"

launch
sleep 25
shoot gate2-02-second-launch
dump gate2-02
adb logcat -d > "$OUT/logcat-second.txt" || true
second_marker=$(grep -c "$MARKER" "$OUT/logcat-second.txt" || true)
second_patch=$(active_patch "$OUT/logcat-second.txt")
echo "marker on the next cold launch: $second_marker (above 0 is one accepted proof)"
echo "patch loaded on the next cold launch: ${second_patch:-none} (a number is the other)"

[ "$first_marker" = "0" ] || fail "the launch that downloaded the patch already ran the patched code, so the patch was not applied on the next launch as promised"
[ -z "$first_patch" ] || fail "the launch that downloaded patch $first_patch already had it loaded, so it proved nothing about the next launch"
[ "$second_marker" -gt 0 ] || [ -n "$second_patch" ] \
  || fail "the next cold launch ran neither the marker nor a signature-verified patch: the patch did not apply"
if [ "$second_marker" -gt 0 ]; then
  echo "gate 2 passed: old code while downloading, the marker ran on the next cold launch"
else
  echo "gate 2 passed: old code while downloading, patch $second_patch verified and loaded on the next cold launch"
fi
echo "both gates passed"
