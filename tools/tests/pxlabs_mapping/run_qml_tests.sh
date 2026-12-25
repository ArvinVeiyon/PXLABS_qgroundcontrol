#!/usr/bin/env bash
# Runs the recorder fake-bus tests with the Windows Qt used for the G-Control build.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"
QT="${QT_BIN:-/mnt/e/qgc-autonav-qt/6.11.1/msvc2022_64/bin}"
for f in PXLABSMappingRecorder PXLABSMapLive PXLABSLocator PXLABSCleanMap PXLABSPlaces PXLABSZones PXLABSMissions PXLABSNav PXLABSMapCreate PXLABSSafety; do
  sed "/^import QGroundControl$/d" "$repo/src/FlyView/$f.qml" > "$here/qml/$f.qml"
done
cd "$here/qml"
set +e
PATH="$QT:$PATH" "$QT/qmltestrunner.exe" -platform offscreen -import . -input . -o results.txt,txt; rc=$?; cat results.txt; exit $rc
