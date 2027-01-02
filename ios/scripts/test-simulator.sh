#!/bin/bash
# Use only on an isolated CI simulator. EventKit tests create temporary calendars.
set -euo pipefail
cd "$(dirname "$0")/.."
runtime=$(xcrun simctl list runtimes available -j | python3 -c '
import json, sys
items = [r for r in json.load(sys.stdin)["runtimes"] if ".iOS-" in r["identifier"] and r["isAvailable"]]
print(max(items, key=lambda r: tuple(map(int, r["version"].split("."))))["identifier"])')
major=${runtime##*.iOS-}
major=${major%%-*}
device_type=$(xcrun simctl list runtimes available -j | python3 -c '
import json, sys
runtime = next(r for r in json.load(sys.stdin)["runtimes"] if r["identifier"] == sys.argv[1])
print(next(d["identifier"] for d in runtime["supportedDeviceTypes"] if d["name"].startswith("iPhone")))' "$runtime")
device=$(xcrun simctl create "OurCalendar-CI-$$" "$device_type" "$runtime")
trap 'xcrun simctl shutdown "$device" || true; xcrun simctl delete "$device"' EXIT
xcrun simctl bootstatus "$device" -b
xcrun simctl privacy "$device" grant calendar com.entaku.ourcalendar

scheme=OurCalendarLocal
if (( major < 27 )); then
  echo "::warning::StoreKit integration requires the tested iOS 27+ runtime. Running EventKit and unit tests only."
  scheme=OurCalendar
fi
results=$(mktemp -d)/Tests.xcresult
echo "Testing $scheme on $runtime ($device_type)"
xcodebuild -project OurCalendar.xcodeproj -scheme "$scheme" -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO \
  -resultBundlePath "$results" CODE_SIGNING_ALLOWED=NO "$@" build test
xcrun xcresulttool get test-results tests --path "$results" | python3 -c '
import json, sys
def cases(nodes):
    for node in nodes:
        if node["nodeType"] == "Test Case":
            yield node
        yield from cases(node.get("children", []))
tests = list(cases(json.load(sys.stdin)["testNodes"]))
required = {"testWeekWithLocalEvents()", "testBatchPrivacyAndRetry()"}
if sys.argv[1] == "OurCalendarLocal":
    required.add("testStoreKitPlans()")
missing = required - {t["name"] for t in tests if t.get("result") == "Passed"}
if missing:
    sys.exit("Required integration tests did not pass: " + ", ".join(sorted(missing)))
print("Verified " + ", ".join(sorted(required)))' "$scheme"
