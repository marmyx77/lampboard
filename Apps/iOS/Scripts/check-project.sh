#!/bin/bash
#
# Gate (decision Q12): the Xcode project in use is the one project.yml generates.
#
# The project is an output of XcodeGen. A setting changed by hand in Xcode would
# build, pass the tests and be lost at the next generation, or worse, be the only
# place a fix lives. So the gate generates the project again, from the same
# project.yml and the same sources, in a scratch copy, and compares it byte for
# byte with the one in use: project.pbxproj, the shared schemes and Info.plist.
#
# Runs on a Mac with XcodeGen (2.46.0 is the version the project was written for).
#
#   Scripts/check-project.sh            compare the project next to project.yml
#   Scripts/check-project.sh --bite     edit a copy of the project by hand and
#                                       show that the comparison turns red
#
# Exit: 0 green, 1 red, 2 cannot check (no XcodeGen, no project).

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_NAME="LampBoardMobile"
export PATH="$HOME/bin:$PATH"

command -v xcodegen >/dev/null || { echo "check-project: xcodegen is not installed - cannot check"; exit 2; }

# The files XcodeGen produces, relative to the folder of project.yml.
outputs() {
    (cd "$1" && find "$PROJECT_NAME.xcodeproj/project.pbxproj" "$PROJECT_NAME.xcodeproj/xcshareddata" \
        Support/Info.plist -type f 2>/dev/null | LC_ALL=C sort)
}

# Generates the project afresh in a scratch copy of the folder and prints its path.
fresh() {
    local scratch
    scratch="$(mktemp -d /tmp/lbprobe-app-check.XXXXXX)"
    (cd "$HERE" && tar --exclude "./$PROJECT_NAME.xcodeproj" --exclude ./Support/Info.plist --exclude ./build \
        -cf - .) | (cd "$scratch" && tar -xf -)
    (cd "$scratch" && xcodegen generate --spec project.yml --quiet >/dev/null 2>&1) || {
        echo "check-project: xcodegen failed on project.yml" >&2
        rm -rf "$scratch"
        return 1
    }
    echo "$scratch"
}

# Compares the generated outputs of two folders; prints what differs.
compare() {
    local expected="$1" actual="$2" status=0 file
    if [ ! -f "$actual/$PROJECT_NAME.xcodeproj/project.pbxproj" ]; then
        echo "  no $PROJECT_NAME.xcodeproj in $actual"
        return 1
    fi
    if [ "$(outputs "$expected")" != "$(outputs "$actual")" ]; then
        echo "  the generated files differ in number or name:"
        diff <(outputs "$expected") <(outputs "$actual") | sed 's/^/    /'
        status=1
    fi
    while IFS= read -r file; do
        if ! cmp -s "$expected/$file" "$actual/$file"; then
            echo "  $file differs from what project.yml generates:"
            diff "$expected/$file" "$actual/$file" 2>/dev/null | head -8 | sed 's/^/    /'
            status=1
        fi
    done < <(outputs "$expected")
    return $status
}

if [ "${1:-}" = "--bite" ]; then
    # The bite: a project edited by hand, the way Xcode would save a changed setting.
    expected="$(fresh)" || exit 2
    edited="$(mktemp -d /tmp/lbprobe-app-bite.XXXXXX)"
    cp -R "$expected/." "$edited/"
    pbx="$edited/$PROJECT_NAME.xcodeproj/project.pbxproj"
    perl -0pi -e 's/SWIFT_VERSION = 5\.0;/SWIFT_VERSION = 6.0;/' "$pbx"
    if cmp -s "$pbx" "$expected/$PROJECT_NAME.xcodeproj/project.pbxproj"; then
        echo "check-project --bite: the hand edit did not change the file - the bite proves nothing"
        rm -rf "$expected" "$edited"
        exit 1
    fi
    if compare "$expected" "$edited" >/dev/null; then
        echo "check-project --bite: a project edited by hand passed - THE GATE DOES NOT BITE"
        rm -rf "$expected" "$edited"
        exit 1
    fi
    echo "check-project --bite: a project edited by hand is red, as it must be"
    rm -rf "$expected" "$edited"
    exit 0
fi

expected="$(fresh)" || exit 2
# Twice from the same inputs must be identical, or the comparison means nothing.
again="$(fresh)" || exit 2
if ! compare "$expected" "$again" >/dev/null; then
    echo "check-project: XcodeGen does not generate the same project twice - cannot check"
    rm -rf "$expected" "$again"
    exit 2
fi
rm -rf "$again"

if compare "$expected" "$HERE"; then
    echo "check-project: the project in use is the one project.yml generates"
    rm -rf "$expected"
    exit 0
fi
echo "check-project: the project in use is NOT the one project.yml generates (edited by hand, or stale)"
rm -rf "$expected"
exit 1
