#!/usr/bin/env bash
# Builds the release APK. Tries the on-device AI runtime first and falls back to
# older / no runtime so that you ALWAYS get an installable APK.
set -uo pipefail

SCAFFOLD="$(mktemp -d)"
(cd "$SCAFFOLD" && flutter create --platforms=android --org com.localbiz --project-name localbiz_ai app) \
  || { echo "flutter create failed"; exit 1; }

BUILT=""
for V in 0.10.24 0.10.14 none; do
  echo "::group::Build attempt (AI runtime: $V)"
  rm -rf android build/app
  cp -r "$SCAFFOLD/app/android" android
  if ! python3 tool/patch_android.py --llm "$V"; then
    echo "patch failed for $V"; echo "::endgroup::"; continue
  fi
  if flutter build apk --release 2>&1 | tee "build_${V}.log"; then
    BUILT="$V"; echo "::endgroup::"; break
  fi
  echo "::endgroup::"
  echo "::warning::Build with AI runtime '$V' failed, trying the next option"
done

if [ -z "$BUILT" ]; then
  echo "All build attempts failed"; exit 1
fi

APK=build/app/outputs/flutter-apk/app-release.apk
test -s "$APK" || { echo "APK missing"; exit 1; }
cp "$APK" LocalBizAI-release.apk
echo "$BUILT" > ai_runtime.txt
echo "Built with AI runtime: $BUILT"
ls -l LocalBizAI-release.apk
sha256sum LocalBizAI-release.apk
