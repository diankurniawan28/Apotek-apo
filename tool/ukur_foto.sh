set -eu
adb shell svc wifi disable
adb shell svc data disable
adb install build/app/outputs/flutter-apk/ukur.apk
adb logcat -c
adb shell am start -W -n id.apotekpribadi.app/.MainActivity || true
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
