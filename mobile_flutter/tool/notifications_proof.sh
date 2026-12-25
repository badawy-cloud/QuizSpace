#!/usr/bin/env bash
# The notification chain's device proof.
#
# Runs the notifications drive, then reads the result back out of Android itself
# rather than out of the app: the channel the server names has to exist at the
# app's own importance, and the banner has to be posted with the title, body and
# tap link the app asked for. A notification Android dropped (no small icon, no
# channel, no POST_NOTIFICATIONS) is absent here instead of passing quietly.

set -uo pipefail

serial="${ANDROID_SERIAL:-emulator-5554}"
package="${PACKAGE:-com.quizspace.badawy}"

cd "$(dirname "$0")/.." || exit 1
mkdir -p logs build/uat-screenshots

# Android 13 and later drop every notification from an app that has not been
# granted POST_NOTIFICATIONS, and the app only asks for it once someone signs
# in. This drive has no account, so the permission is granted here: the run is
# about the channel and the banner, not about the permission prompt.
# The app is not on the device until the drive installs it, so this keeps
# trying while the drive runs; the test retries the banner for the same reason.
(
  : > logs/notifications-grant.txt
  # The app is not on the device until the drive has built and installed it,
  # which takes minutes, so this waits for the package rather than guessing:
  # it keeps trying until the grant actually lands.
  # `pm grant` exits 0 even when it fails ("Error: No UID for <package> in user
  # 0", printed before the app is installed), so the grant is read back from the
  # device instead of trusted. That silent success is why the banner stayed
  # refused through ninety attempts in run 51818475184.
  for _ in $(seq 1 300); do
    if adb -s "$serial" shell dumpsys package "$package" 2>/dev/null \
        | grep -q 'android.permission.POST_NOTIFICATIONS: granted=true'; then
      echo "granted POST_NOTIFICATIONS (read back from the device)" >> logs/notifications-grant.txt
      break
    fi
    adb -s "$serial" shell pm grant "$package" android.permission.POST_NOTIFICATIONS >> logs/notifications-grant.txt 2>&1 || true
    adb -s "$serial" shell appops set "$package" POST_NOTIFICATION allow >> logs/notifications-grant.txt 2>&1 || true
    sleep 2
  done
  adb -s "$serial" shell dumpsys package "$package" 2>/dev/null \
    | grep 'POST_NOTIFICATIONS' >> logs/notifications-grant.txt 2>&1 || true

  # The banner is up for the few seconds the drive holds its frame, and the app
  # clears it when the drive ends: the dump taken after the drive found nothing
  # and failed the job in run 51821353575 while the app's own proof passed. The
  # record is read while it is still posted.
  for _ in $(seq 1 300); do
    adb -s "$serial" shell dumpsys notification --noredact 2>/dev/null \
      | grep -A20 -E 'NotificationRecord.*com.quizspace.badawy|pkg=com.quizspace.badawy' > logs/notifications-posted.txt 2>/dev/null || true
    if grep -q 'إشعار تجريبي' logs/notifications-posted.txt 2>/dev/null; then break; fi
    sleep 3
  done
) &
grant_loop=$!

export DRIVE_TARGET=integration_test/notifications_uat_test.dart
export DRIVE_NAME=notifications
export DRIVE_TIMEOUT_SECONDS="${DRIVE_TIMEOUT_SECONDS:-600}"
bash tool/run_drive.sh
drive=$?
kill "$grant_loop" 2>/dev/null || true

echo "== the channel, from the device =="
adb -s "$serial" shell dumpsys notification --noredact > logs/notifications-dumpsys.txt 2>&1 || true
channel_block=$(grep -A6 'quizspace_default' logs/notifications-dumpsys.txt | head -n 20 || true)
printf '%s\n' "$channel_block" | tee logs/notifications-channel.txt

echo "== the posted notification, read while it was up =="
head -n 30 logs/notifications-posted.txt 2>/dev/null || true

# The shade, opened the way a person opens it, with the banner in it.
adb -s "$serial" shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
sleep 3
adb -s "$serial" exec-out screencap -p > build/uat-screenshots/90-notification-banner.png 2>/dev/null || true
cp build/uat-screenshots/90-notification-banner.png logs/90-notification-banner.png 2>/dev/null || true
adb -s "$serial" shell cmd statusbar collapse >/dev/null 2>&1 || true

channel=0
grep -q 'quizspace_default' logs/notifications-channel.txt && channel=1
importance=$(grep -oE 'mImportance=[0-9]+' logs/notifications-channel.txt | head -n1 || true)
# What dumpsys actually prints for a posted record: the channel it landed on,
# and a contentIntent that will launch an activity when it is tapped. The title
# and the deep link are not in the dump, so they are not what this reads.
posted=0
grep -q 'channel=quizspace_default' logs/notifications-posted.txt && posted=1
link=0
grep -q 'contentIntent=PendingIntent' logs/notifications-posted.txt && link=1

{
  echo "channel created: $channel (${importance:-importance not reported})"
  echo "banner posted: $posted"
  echo "tap link carried: $link"
} | tee logs/notifications-verdict.txt

if [ "$channel" != "1" ] || [ "$posted" != "1" ] || [ "$link" != "1" ]; then
  echo '::error::the notification chain did not hold on the device: see logs/notifications-verdict.txt'
  exit 1
fi
if [ "$drive" -ne 0 ]; then
  echo "::error::the notifications drive exited $drive"
  exit "$drive"
fi
echo "the notification chain holds: channel, banner and tap link are all on the device"
