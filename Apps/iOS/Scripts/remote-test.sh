#!/bin/bash
#
# The Mac half of build.sh: generate, check, build, test on simulators, take
# screenshots. Runs inside the copy build.sh sends over; also usable by hand on
# a Mac from the Apps/iOS folder.
#
#   Scripts/remote-test.sh [--build-only] [--unit-only] [--screenshots] [--keep]
#   Scripts/remote-test.sh --only <test>[,<test>…]   just those tests (unit or UI,
#                          as -only-testing names them), on the iPhone and the iPad
#
# Simulators are headless (simctl boot): no simulator window is ever opened.
# They are named $LAMPBOARD_IOS_SIM_PREFIX-iphone and -ipad, and deleted at the
# end unless --keep. The last line is the verdict: RESULT: PASS, FAIL or DEFERRED.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$HERE" || exit 2
export PATH="$HOME/bin:/opt/homebrew/bin:$PATH"

DERIVED="${LAMPBOARD_IOS_DERIVED:-/tmp/lbprobe-app-dd}"
PREFIX="${LAMPBOARD_IOS_SIM_PREFIX:-lbprobe-app}"
RESULTS="$HERE/build/results"
SHOTS="$HERE/build/screenshots"
IPHONE_TYPE="${LAMPBOARD_IOS_IPHONE:-com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro}"
IPAD_TYPE="${LAMPBOARD_IOS_IPAD:-com.apple.CoreSimulator.SimDeviceType.iPad-Pro-11-inch-M5-12GB}"
SCHEME="LampBoardMobile"
BUNDLE="com.lampboard.ios"

BUILD_ONLY=0 UNIT_ONLY=0 SCREENSHOTS=0 KEEP=0 ONLY_UI="" ONLY=""
while [ $# -gt 0 ]; do
    argument="$1"; shift
    case "$argument" in
        --only) ONLY="${1:?--only needs a list of tests}"; shift ;;
        --build-only) BUILD_ONLY=1 ;;
        --unit-only) UNIT_ONLY=1 ;;
        --screenshots) SCREENSHOTS=1 ;;
        --keep) KEEP=1 ;;
        --fake-node-only) ONLY_UI="/FakeNodeUITests" ;;
        --lampd-node-only) ONLY_UI="/LampDNodeUITests" ;;
        --actions-only) ONLY_UI="/ActionsUITests" ;;
        *) echo "remote-test: unknown option $argument"; exit 2 ;;
    esac
done
case "$ONLY" in *[!A-Za-z0-9_/,]*) echo "remote-test: invalid --only"; exit 2 ;; esac

# The fake node, for FakeNodeUITests: xcodebuild hands TEST_RUNNER_<name> to the
# test runner as <name>. Without it those tests skip.
for name in FAKE_NODE_HOST FAKE_NODE_PORT FAKE_NODE_USER FAKE_NODE_KEY FAKE_NODE_FINGERPRINT \
            LAMPD_NODE_HOST LAMPD_NODE_LIVE_PORT LAMPD_NODE_FILES_PORT LAMPD_NODE_USER LAMPD_NODE_READ_KEY \
            LAMPD_NODE_ACTION_KEY LAMPD_NODE_FINGERPRINT PUSH_RELAY PUSH_TOKEN MAC_INVITE_B64 INBOX_CONTROL; do
    value="$(eval "printf '%s' \"\${LAMPBOARD_$name:-}\"")"
    [ -n "$value" ] && export "TEST_RUNNER_LAMPBOARD_$name=$value"
done

# Every wait is bounded: a hung xcodebuild must end as a failure, not as a night.
bounded() { local seconds=$1; shift; perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$seconds" "$@"; }

mkdir -p "$RESULTS" "$SHOTS"
rm -f "$SHOTS"/*.png
FAILED=0

echo "== gate: nobody edited the generated project since XcodeGen made it (Q12)"
Scripts/check-project.sh --untouched || { echo "RESULT: FAIL (project gate: edited by hand)"; exit 1; }

echo "== generate"
bounded 300 xcodegen generate --spec project.yml --quiet || { echo "RESULT: FAIL (xcodegen)"; exit 1; }
Scripts/check-project.sh --stamp

echo "== gate: the project in use is project.yml's (Q12)"
Scripts/check-project.sh || { echo "RESULT: FAIL (project gate)"; exit 1; }
Scripts/check-project.sh --bite || { echo "RESULT: FAIL (project gate does not bite)"; exit 1; }

echo "== gate: the Core and NodeLink are the repository's, at its pins"
Scripts/check-core-package.sh || { echo "RESULT: FAIL (core package gate)"; exit 1; }
Scripts/check-core-package.sh --bite || { echo "RESULT: FAIL (core package gate does not bite)"; exit 1; }

echo "== gate: the terminal is the vendored SwiftTerm, every patch written down"
Scripts/check-vendor.sh || { echo "RESULT: FAIL (vendor gate)"; exit 1; }
Scripts/check-vendor.sh --bite || { echo "RESULT: FAIL (vendor gate does not bite)"; exit 1; }
# The project's packages resolve to the committed pins, never to whatever is newest.
mkdir -p "$SCHEME.xcodeproj/project.xcworkspace/xcshareddata/swiftpm"
cp Package.resolved "$SCHEME.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"

echo "== gate: the demo does not use the network"
if grep -nE 'URLSession|NWConnection|NWBrowser|URLRequest|import Network|SSHClient|CFStream' \
        Sources/Data/Demo*.swift Sources/Data/LightsStore.swift; then
    echo "RESULT: FAIL (a network call in the demo)"; exit 1
fi
echo "  no network API in the demo's files"

echo "== build for testing"
bounded 2400 xcodebuild -project "$SCHEME.xcodeproj" -scheme "$SCHEME" -configuration Debug \
    -destination "generic/platform=iOS Simulator" -derivedDataPath "$DERIVED" \
    -skipPackagePluginValidation -skipMacroValidation -onlyUsePackageVersionsFromResolvedFile build-for-testing > "$RESULTS/build.log" 2>&1
if [ $? -ne 0 ]; then
    grep -E "error:" "$RESULTS/build.log" | grep -v '^ *|' | sort -u | head -30
    echo "RESULT: FAIL (build)"; exit 1
fi
echo "  build ok · SwiftTerm $(git -C "$DERIVED/SourcePackages/checkouts/SwiftTerm" rev-parse --short HEAD 2>/dev/null)"
[ "$BUILD_ONLY" = 1 ] && { echo "RESULT: PASS (build only)"; exit 0; }

# The Mac's own gate clicks real windows on this account; simulators wait for it.
if ps -axo command | grep -E 'Scripts/test\.sh|LampBoardE2E' | grep -v grep >/dev/null; then
    echo "  the Mac's gate (Scripts/test.sh) is running on this account: simulator tests deferred"
    echo "RESULT: DEFERRED (built, not tested)"
    exit 3
fi

simulator() { # name type -> udid, created if missing, booted headless
    local name="$1" type="$2" udid
    udid="$(xcrun simctl list devices | grep -F "$name (" | grep -oE '[0-9A-F-]{36}' | head -1)"
    if [ -z "$udid" ]; then
        udid="$(xcrun simctl create "$name" "$type" com.apple.CoreSimulator.SimRuntime.iOS-27-0)"
        # English and a US keyboard, whatever the Mac's own region (Q13): the
        # screenshots show the status bar's date and the keyboard's language.
        xcrun simctl boot "$udid" >/dev/null 2>&1
        bounded 300 xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1
        xcrun simctl spawn "$udid" defaults write -g AppleLanguages -array en-US
        xcrun simctl spawn "$udid" defaults write -g AppleLocale en_US
        xcrun simctl spawn "$udid" defaults write -g AppleKeyboards -array "en_US@sw=QWERTY;hw=Automatic"
        xcrun simctl shutdown "$udid" >/dev/null 2>&1
    fi
    xcrun simctl boot "$udid" >/dev/null 2>&1
    bounded 300 xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1
    echo "$udid"
}

summary() { # result bundle -> "passed failed skipped total"
    xcrun xcresulttool get test-results summary --path "$1" --format json 2>/dev/null | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
    print(d.get("passedTests", 0), d.get("failedTests", 0), d.get("skippedTests", 0), d.get("totalTestCount", 0))
except Exception:
    print("0 0 0 0")'
}

failures() { # result bundle, log -> every failed test by name, and what it did last
    xcrun xcresulttool get test-results summary --path "$1" --format json 2>/dev/null | python3 -c '
import json, re, sys
log = open(sys.argv[1], errors="replace").read().splitlines()
try:
    failed = json.load(sys.stdin).get("testFailures") or []
except Exception:
    failed = []
# A log line names the place; the summary names every test, also one that failed with no line of its own.
places = {}
for line in log:
    m = re.search(r"/([A-Za-z0-9+]+\.swift:[0-9]+): error: -\[[^ ]+ (\w+)\]", line)
    if m: places.setdefault(m.group(2), m.group(1))
for f in failed[:30]:
    test = (f.get("testName") or "?").rstrip("()")
    print("    %s %s: %s" % (test, places.get(test, ""), (f.get("failureText") or "")[:220]))
    if "matching snapshots" in (f.get("failureText") or ""):
        # What it was doing when the app stopped answering: its last steps.
        start = next((i for i, l in enumerate(log) if "Test Case" in l and test in l and "started" in l), None)
        if start is None: continue
        end = next((i for i in range(start + 1, len(log)) if "Test Case" in log[i] and test in log[i]), len(log))
        steps = [l.strip() for l in log[start:end] if re.match(r"\s*t = ", l)]
        for l in steps[-12:]: print("        " + l[:200])
if not failed:
    for test, place in places.items(): print("    %s %s" % (test, place))
' "$2"
}

run_tests() { # label udid only-testing (one, or several separated by commas)
    local label="$1" udid="$2" only="$3" bundle="$RESULTS/$1.xcresult" name
    local selected=()
    for name in ${only//,/ }; do selected+=("-only-testing:$name"); done
    rm -rf "$bundle"
    bounded 2400 xcodebuild test-without-building -project "$SCHEME.xcodeproj" -scheme "$SCHEME" \
        -destination "id=$udid" -derivedDataPath "$DERIVED" "${selected[@]}" \
        -collect-test-diagnostics never -resultBundlePath "$bundle" > "$RESULTS/$label.log" 2>&1
    local status=$?
    read -r passed failed skipped total < <(summary "$bundle")
    echo "  $label: $passed passed, $failed failed, $skipped skipped of $total"
    failures "$bundle" "$RESULTS/$label.log"
    if [ $status -ne 0 ] || [ "${failed:-1}" != 0 ] || [ "${total:-0}" = 0 ]; then FAILED=1; fi
}

shoot() { # udid name [args...]
    local udid="$1" name="$2"; shift 2
    xcrun simctl terminate "$udid" "$BUNDLE" >/dev/null 2>&1
    xcrun simctl launch "$udid" "$BUNDLE" -demo-frozen-at 30 -ui-testing "$@" >/dev/null
    sleep 4
    xcrun simctl io "$udid" screenshot "$SHOTS/$name.png" >/dev/null 2>&1 && echo "  $name.png"
}

echo "== simulators"
IPHONE="$(simulator "$PREFIX-iphone" "$IPHONE_TYPE")"
IPAD="$(simulator "$PREFIX-ipad" "$IPAD_TYPE")"
echo "  $PREFIX-iphone $IPHONE · $PREFIX-ipad $IPAD"

if [ -n "$ONLY" ]; then
    echo "== the tests asked for"
    run_tests only-iphone "$IPHONE" "$ONLY"
    run_tests only-ipad "$IPAD" "$ONLY"
    UNIT_ONLY=1 ONLY_UI="-"
fi
if [ -z "$ONLY_UI" ]; then
    echo "== unit tests"
    run_tests unit-iphone "$IPHONE" LampBoardMobileTests
fi
if [ "$UNIT_ONLY" = 0 ]; then
    echo "== UI tests"
    run_tests ui-iphone "$IPHONE" "LampBoardMobileUITests$ONLY_UI"
    run_tests ui-ipad "$IPAD" "LampBoardMobileUITests$ONLY_UI"
    # The screenshots the UI tests took of a real machine (FakeNodeUITests).
    for label in ui-iphone ui-ipad; do
        [ -d "$RESULTS/$label.xcresult" ] || continue
        rm -rf "$RESULTS/$label-attachments"
        xcrun xcresulttool export attachments --path "$RESULTS/$label.xcresult" \
            --output-path "$RESULTS/$label-attachments" >/dev/null 2>&1 || continue
        python3 - "$RESULTS/$label-attachments" "$SHOTS" <<'PY'
import json, os, shutil, sys
folder, shots = sys.argv[1], sys.argv[2]
try:
    manifest = json.load(open(os.path.join(folder, "manifest.json")))
except Exception:
    sys.exit(0)
for test in manifest:
    for attachment in test.get("attachments", []):
        name = attachment.get("suggestedHumanReadableName", "")
        exported = attachment.get("exportedFileName")
        base = name.split("_")[0] if name else ""
        if exported and base.startswith(("iphone-", "ipad-")):
            shutil.copy(os.path.join(folder, exported), os.path.join(shots, base + ".png"))
            print("  " + base + ".png (from the UI test)")
PY
    done
fi

if [ "$SCREENSHOTS" = 1 ]; then
    echo "== screenshots (simctl io)"
    APP="$DERIVED/Build/Products/Debug-iphonesimulator/$SCHEME.app"
    for udid in "$IPHONE" "$IPAD"; do
        xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 \
            --cellularBars 4 --wifiBars 3 >/dev/null 2>&1
        xcrun simctl install "$udid" "$APP"
    done
    # A first launch after the install draws late: warm each device up once.
    for udid in "$IPHONE" "$IPAD"; do
        xcrun simctl launch "$udid" "$BUNDLE" -demo-frozen-at 30 -ui-testing -reset-state >/dev/null 2>&1
        sleep 8
    done
    shoot "$IPHONE" iphone-lights -reset-state
    shoot "$IPHONE" iphone-reading -open-url "lampboard://session/demo-docs-0001?view=reading"
    shoot "$IPHONE" iphone-terminal -open-url "lampboard://session/demo-api-00002?view=terminal"
    shoot "$IPHONE" iphone-terminal-off -open-url "lampboard://session/demo-docs-0001?view=terminal"
    shoot "$IPHONE" iphone-empty -reset-state -no-demo
    # The tabs at the foot: the Inbox with its answers under the rows, and Today.
    shoot "$IPHONE" iphone-inbox -demo -open-url "lampboard://inbox"
    shoot "$IPHONE" iphone-today -demo -open-url "lampboard://today"
    # Dynamic Type at an accessibility size: what a fixed layout would cut.
    xcrun simctl ui "$IPHONE" content_size accessibility-large >/dev/null 2>&1
    shoot "$IPHONE" iphone-lights-large -reset-state -demo
    shoot "$IPHONE" iphone-terminal-large -open-url "lampboard://session/demo-api-00002?view=terminal"
    xcrun simctl ui "$IPHONE" content_size large >/dev/null 2>&1
    shoot "$IPAD" ipad-lights -reset-state -demo
    shoot "$IPAD" ipad-terminal -hardware-keyboard -open-url "lampboard://session/demo-api-00002?view=terminal"
    shoot "$IPAD" ipad-terminal-touch -open-url "lampboard://session/demo-api-00002?view=terminal"
    shoot "$IPAD" ipad-reading -open-url "lampboard://session/demo-docs-0001?view=reading"
    shoot "$IPAD" ipad-inbox -demo -open-url "lampboard://inbox"
    shoot "$IPAD" ipad-today -demo -open-url "lampboard://today"
fi

if [ "$KEEP" = 0 ]; then
    for udid in "$IPHONE" "$IPAD"; do
        xcrun simctl shutdown "$udid" >/dev/null 2>&1
        xcrun simctl delete "$udid" >/dev/null 2>&1
    done
    echo "  simulators shut down and deleted"
fi

[ "$FAILED" = 0 ] && { echo "RESULT: PASS"; exit 0; }
echo "RESULT: FAIL"
exit 1
