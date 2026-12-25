#!/usr/bin/env bash
# Host-side frames for a drive.
#
# A Flutter surface capture has no system bars in it, so the bars have to be
# photographed by the phone itself. The app prints
#
#     UAT: holding the <label> frame for the device capture
#
# before it holds a screen for six seconds. This watches the device log for that
# line and photographs the display twice while the frame is held, named after
# the screen, so the artifact holds "the secret word board" rather than "frame
# 137". Between holds it takes one slow heartbeat frame every 30 seconds, for a
# screen that never announced itself.
#
# Why it is not a fixed timer any more: a screencap every two seconds for up to
# five minutes *while* a drive runs on a software-GPU emulator is what starved
# the device on 22 December. Five seconds, and only while a frame is held, is
# what the emulator can afford.
#
#   device_frames.sh start <drive-name>
#   device_frames.sh stop  <drive-name>

set -uo pipefail

mode="${1:?start|stop}"
label="${2:-drive}"
root="$(cd "$(dirname "$0")/.." && pwd)"
frames="$root/logs/device-frames"
pidfile="/tmp/uat-device-frames.pid"
serial="${ANDROID_SERIAL:-emulator-5554}"

capture() {
  local screen="$1"
  local file
  file=$(printf '%s/%s-%s.png' "$frames" "$(date +%H%M%S)" "$screen")
  adb -s "$serial" exec-out screencap -p > "$file" 2>/dev/null || true
  if [ -s "$file" ]; then
    printf '%s %s bytes\n' "$file" "$(stat -c%s "$file")" >> "$root/logs/frames-$label.txt"
  else
    rm -f "$file"
  fi
}

case "$mode" in
  start)
    mkdir -p "$frames" "$root/logs"
    : > "$root/logs/frames-$label.txt"
    adb -s "$serial" logcat -c 2>/dev/null || true
    rm -f "$pidfile"
    setsid bash "$0" __run "$label" >/dev/null 2>&1 &
    sleep 1
    echo "frame sampler started for $label (pid $(cat "$pidfile" 2>/dev/null || echo unknown))"
    ;;

  stop)
    if [ -f "$pidfile" ]; then
      pid=$(cat "$pidfile")
      rm -f "$pidfile"
      # The sampler is its own session, so the negative pid reaches the logcat
      # reader and the heartbeat loop with it.
      kill -TERM -"$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
    fi
    sleep 1
    count=$(ls "$frames"/*.png 2>/dev/null | wc -l)
    echo "device frames: $count" | tee -a "$root/logs/frames-$label.txt"
    ;;

  __run)
    echo $$ > "$pidfile"
    heartbeat=''
    finish() {
      [ -n "$heartbeat" ] && kill "$heartbeat" 2>/dev/null
      pkill -P $$ 2>/dev/null
      exit 0
    }
    trap finish TERM INT
    (
      while :; do
        sleep 30
        capture heartbeat
      done
    ) &
    heartbeat=$!
    adb -s "$serial" logcat -v brief -s flutter:V 2>/dev/null | while IFS= read -r line; do
      case "$line" in
        *"UAT: holding the "*)
          screen=${line#*UAT: holding the }
          screen=${screen%% frame for the device capture*}
          screen=$(printf '%s' "$screen" | tr -c 'A-Za-z0-9._-' '_')
          sleep 1
          capture "$screen"
          sleep 4
          capture "$screen"
          ;;
      esac
    done
    ;;

  *)
    echo "usage: $0 start|stop <drive-name>" >&2
    exit 2
    ;;
esac
