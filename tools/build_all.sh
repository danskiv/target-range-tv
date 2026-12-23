#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

GODOT_BIN="${GODOT_BIN:-/home/ubuntu/.local/bin/godot4}"
GDLINT_BIN="${GDLINT_BIN:-/home/ubuntu/.local/bin/gdlint}"
APKSIGNER_BIN="${APKSIGNER_BIN:-/home/ubuntu/.local/opt/android-arm64-tools/android-sdk/build-tools/37.0.0/apksigner}"
if [[ ! -x "$APKSIGNER_BIN" ]]; then
  APKSIGNER_BIN="$(command -v apksigner)"
fi

export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-17-openjdk-arm64}"
export ANDROID_HOME="${ANDROID_HOME:-/home/ubuntu/.local/opt/android-arm64-tools/android-sdk}"

TV_DIR="$ROOT_DIR/tv-godot"
CTRL_DIR="$ROOT_DIR/controller-android"
DIST_DIR="$ROOT_DIR/dist"
TV_APK="$DIST_DIR/PulseStrikeTV-v3.0-alpha.apk"
CTRL_APK="$DIST_DIR/PulseStrikeController-v3.0-alpha.apk"

mkdir -p "$DIST_DIR"

echo "=== [1/5] gdlint check (tv-godot/) ==="
"$GDLINT_BIN" "$TV_DIR"

echo "=== [2/5] Godot headless unit tests ==="
"$GODOT_BIN" --headless --audio-driver Dummy --path "$TV_DIR" -s res://tests/run_tests.gd

echo "=== [3/5] Export TV Host APK (Godot 4.8 Android Debug) ==="
"$GODOT_BIN" --headless --path "$TV_DIR" --export-debug "Android" "$TV_APK"
"$APKSIGNER_BIN" verify --print-certs "$TV_APK"

echo "=== [4/5] Build & test Kotlin Controller APK ==="
(
  cd "$CTRL_DIR"
  ./gradlew testDebugUnitTest assembleDebug --no-daemon
)
cp -f "$CTRL_DIR/app/build/outputs/apk/debug/app-debug.apk" "$CTRL_APK"
"$APKSIGNER_BIN" verify --print-certs "$CTRL_APK"

echo "=== [5/5] Deliverable Artifacts & SHA256 Checksums ==="
ls -lh "$TV_APK" "$CTRL_APK"
sha256sum "$TV_APK" "$CTRL_APK"
echo "BUILD ALL: PASS"
