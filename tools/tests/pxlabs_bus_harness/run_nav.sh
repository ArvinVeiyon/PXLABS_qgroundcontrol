#!/usr/bin/env bash
# Build + run the PXLABS bus harness on Windows from WSL, then analyse.
set -e
H=$(cd "$(dirname "$0")" && pwd)
WH=$(wslpath -w "$H")
QT='E:\qgc-autonav-qt\6.11.1\msvc2022_64'
BUILD='E:\gc6-release\bus_harness_build'
RUN=/mnt/e/gc6-release/bus_harness_nav_run
CMAKE="/mnt/c/Program Files/CMake/bin/cmake.exe"
# Windows Python used for the fake CLI (override with PXF_PYTHON)
PY="${PXF_PYTHON:-$(powershell.exe -NoProfile -Command "py -c 'import sys;print(sys.executable)'" | tr -d '\r')}"
if [ ! -f "$(wslpath "$BUILD")/CMakeCache.txt" ]; then
  "$CMAKE" -S "$WH" -B "$BUILD" -G "Visual Studio 17 2022" -A x64 -DCMAKE_PREFIX_PATH="$QT" >/dev/null
fi
"$CMAKE" --build "$BUILD" --config Release -- /m /v:m > "$(wslpath "$BUILD")/build.log" 2>&1 || { echo "BUILD FAILED"; grep -E "error" "$(wslpath "$BUILD")/build.log" | head; exit 2; }
rm -rf "$RUN"; mkdir -p "$RUN"
grep -v '^import QGroundControl$' "$H/../../../src/FlyView/PXLABSMappingRecorder.qml" > "$RUN/MappingRecorder.qml"
cp "$H/nav_driver.qml" "$RUN/nav_driver.qml"
WRUN=$(wslpath -w "$RUN")
printf '@echo off\r\nset "PATH=%s\\bin;%%PATH%%"\r\nset "QT_PLUGIN_PATH=%s\\plugins"\r\nset "QML_IMPORT_PATH=%s\\qml"\r\n"%s\\Release\\pxlabs_bus_harness.exe" "%s" "%s\\nav_driver.qml" "%s" "%s\\fake_cli.py"\r\n' \
  "$QT" "$QT" "$QT" "$BUILD" "$WRUN" "$WRUN" "$PY" "$WH" > "$RUN/run.bat"
(cd "$RUN" && cmd.exe /c run.bat > "$RUN/stdout.txt" 2>&1) || { echo "HARNESS FAILED exit=$?"; cat "$RUN/stdout.txt"; exit 3; }
python3 "$H/analyse_nav.py" "$RUN/events.log"
