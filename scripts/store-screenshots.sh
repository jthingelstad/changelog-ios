#!/bin/bash
# The App Store's screenshots, from one simulator, into build/store/<name>/.
# They show a fictional account this makes on the Release Notes dev server,
# never a real one. It uploads nothing.
#
#   scripts/store-screenshots.sh "iPhone 18 Pro"
#
# A simulator's id works in place of its name. Start the dev server first,
# with places faked (in Release Notes, Node 24):
#   node --import tsx tools/dev-server.ts --fake-places
# CHANGELOG_DEV_URL picks another port. It needs Node 24 on the PATH.
set -euo pipefail

export CHANGELOG_DEV_URL=${CHANGELOG_DEV_URL:-http://localhost:8790}
name=${1:?a simulator, by name or id}
if [[ $name =~ ^[0-9A-F-]{36}$ ]]; then
  device=$name
else
  device=$(xcrun simctl list devices available | grep -F "    $name (" | tail -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
fi
[[ -n $device ]] || { echo "No simulator named $name." >&2; exit 1; }

root=$(cd "$(dirname "$0")/.." && pwd)
dd=$root/build/ui
out="$root/build/store/$name"
work=$(mktemp -d)
# Kept, so a failure can be read.
result=$dd/store-$(date +%Y%m%d-%H%M%S).xcresult
trap 'xcrun simctl status_bar "$device" clear 2>/dev/null || true; rm -rf "$work"' EXIT

node "$root/scripts/store/account.mjs" "$work/token"

xcrun simctl boot "$device" 2>/dev/null || true
xcrun simctl bootstatus "$device" -b >/dev/null
xcrun simctl ui "$device" appearance light
# A line left in Log by an earlier run would show; the tests install it again.
xcrun simctl uninstall "$device" com.yourversionnumber.changelog
xcrun simctl status_bar "$device" override --dataNetwork wifi --wifiMode active --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100

xcodebuild -project "$root/Changelog.xcodeproj" -scheme Changelog -destination "id=$device" \
  -derivedDataPath "$dd" CODE_SIGN_IDENTITY=- -quiet build-for-testing
TEST_RUNNER_CHANGELOG_STORE_TOKEN=$(<"$work/token") TEST_RUNNER_CHANGELOG_DEV_URL=$CHANGELOG_DEV_URL \
  xcodebuild -project "$root/Changelog.xcodeproj" -scheme Changelog -destination "id=$device" \
  -derivedDataPath "$dd" -only-testing:ChangelogUITests/StoreScreenshots -resultBundlePath "$result" \
  -collect-test-diagnostics never -quiet test-without-building

xcrun xcresulttool export attachments --path "$result" --output-path "$work/shots" >/dev/null
mkdir -p "$out"
# Each keeps the name the test gave it; the App Store takes no transparency.
/usr/bin/python3 - "$work/shots" "$out" <<'PY'
import json, pathlib, re, subprocess, sys
shots, out = map(pathlib.Path, sys.argv[1:])
for test in json.loads((shots / 'manifest.json').read_text()):
    for a in test['attachments']:
        name = re.match(r'\d-[a-z]+', a['suggestedHumanReadableName'])
        if name:
            subprocess.run(['sips', '-s', 'format', 'jpeg', '-s', 'formatOptions', '95', str(shots / a['exportedFileName']),
                            '--out', str(out / (name[0] + '.jpg'))], check=True, stdout=subprocess.DEVNULL)
PY
sips -g pixelWidth -g pixelHeight "$out"/*.jpg | awk '/pixelWidth/{w=$2} /pixelHeight/{print w "x" $2}' | sort | uniq -c
echo "In $out"
