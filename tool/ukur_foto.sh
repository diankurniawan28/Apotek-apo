set -eu
adb shell svc wifi disable
adb shell svc data disable
adb install build/app/outputs/flutter-apk/app-debug.apk
adb logcat -c
adb shell am start -W -n id.apotekpribadi.app/.MainActivity
for i in {1..450}; do
  adb logcat -d -s flutter:I AndroidRuntime:E > "$RUNNER_TEMP/ukur.txt"
  if grep -q 'UKUR_SELESAI' "$RUNNER_TEMP/ukur.txt"; then
    grep 'UKUR_' "$RUNNER_TEMP/ukur.txt" | tee -a "$GITHUB_STEP_SUMMARY"
    grep -q 'UKUR_SELESAI benar=true' "$RUNNER_TEMP/ukur.txt"
    break
  fi
  sleep 2
done
grep -q 'UKUR_SELESAI benar=true' "$RUNNER_TEMP/ukur.txt" || { tail -50 "$RUNNER_TEMP/ukur.txt"; exit 1; }
adb install -r build/app/outputs/flutter-apk/app-debug.apk 2>/dev/null || true
adb shell pm clear id.apotekpribadi.app >/dev/null
adb install build/app/outputs/flutter-apk/distribusi.apk 2>/dev/null || \
  adb install build/app/outputs/flutter-apk/app-debug.apk
adb logcat -c
adb shell am start -W -n id.apotekpribadi.app/.MainActivity || true
adb logcat -c
sleep 5
for i in {1..600}; do
  adb logcat -d -s flutter:I AndroidRuntime:E > "$RUNNER_TEMP/distribusi.txt"
  if grep -q 'DISTRIBUSI_SELESAI' "$RUNNER_TEMP/distribusi.txt"; then
    grep 'DISTRIBUSI' "$RUNNER_TEMP/distribusi.txt" | tee -a "$GITHUB_STEP_SUMMARY"
    exit 0
  fi
  sleep 2
done
tail -50 "$RUNNER_TEMP/distribusi.txt"
exit 1
