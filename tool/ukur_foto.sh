set -eu
adb shell svc wifi disable
adb shell svc data disable
adb install build/app/outputs/flutter-apk/app-debug.apk
adb logcat -c
adb shell am start -W -n id.apotekpribadi.app/.MainActivity
for i in {1..120}; do
  adb logcat -d -s flutter:I AndroidRuntime:E > "$RUNNER_TEMP/ukur.txt"
  if grep -q 'UKUR_SELESAI' "$RUNNER_TEMP/ukur.txt"; then
    grep 'UKUR_' "$RUNNER_TEMP/ukur.txt" | tee -a "$GITHUB_STEP_SUMMARY"
    grep -q 'UKUR_SELESAI benar=true' "$RUNNER_TEMP/ukur.txt"
    exit
  fi
  sleep 2
done
tail -50 "$RUNNER_TEMP/ukur.txt"
exit 1
