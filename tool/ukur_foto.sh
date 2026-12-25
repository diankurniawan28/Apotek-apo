set -eu
adb shell svc wifi disable
adb shell svc data disable
adb install build/app/outputs/flutter-apk/ukur.apk
adb logcat -c
adb shell am start -W -n id.apotekpribadi.app/.MainActivity || true
sleep 5
for i in {1..1500}; do
  adb logcat -d -s flutter:I AndroidRuntime:E UKUR_OCR:I > "$RUNNER_TEMP/ukur.txt"
  if grep -q 'DISTRIBUSI_SELESAI' "$RUNNER_TEMP/ukur.txt"; then
    grep 'DISTRIBUSI\|UKUR ' "$RUNNER_TEMP/ukur.txt" | tee -a "$GITHUB_STEP_SUMMARY"
    grep 'UKUR_OCR' "$RUNNER_TEMP/ukur.txt" | tail -420 | tee -a "$GITHUB_STEP_SUMMARY"
    exit 0
  fi
  sleep 2
done
tail -50 "$RUNNER_TEMP/ukur.txt"
exit 1
