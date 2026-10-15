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
#   Scripts/check-project.sh              compare the project next to project.yml
#   Scripts/check-project.sh --stamp      record what XcodeGen just generated
#   Scripts/check-project.sh --untouched  red if the project was changed since the
#                                         last --stamp (run it BEFORE generating:
#                                         generating first would erase the evidence)
#   Scripts/check-project.sh --bite       edit copies of the project by hand and
#                                         show that both checks turn red
#
# Why two checks: right after `xcodegen generate` the comparison is green by
# construction, so in a pipeline that generates first it can never fail. The
# stamp catches the real accident, a setting changed in Xcode on the generated
# project, before the next generation silently throws it away.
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

STAMP="$HERE/build/project.stamp"

# The fingerprint of the generated files of a folder: one line per file.
fingerprint() {
    local file
    while IFS= read -r file; do
        printf '%s  %s\n' "$(shasum -a 256 < "$1/$file" | cut -d' ' -f1)" "$file"
    done < <(outputs "$1")
}

# Red when the folder's project differs from the fingerprint in the stamp file $2.
untouched() {
    local folder="$1" stamp="$2"
    [ -f "$folder/$PROJECT_NAME.xcodeproj/project.pbxproj" ] || return 0
    [ -f "$stamp" ] || return 0
    if [ "$(fingerprint "$folder")" != "$(cat "$stamp")" ]; then
        diff <(cat "$stamp") <(fingerprint "$folder") | sed 's/^/    /'
        return 1
    fi
}

case "${1:-}" in
    --stamp)
        mkdir -p "$(dirname "$STAMP")"
        fingerprint "$HERE" > "$STAMP"
        echo "check-project: stamped the generated project ($(wc -l < "$STAMP" | tr -d ' ') files)"
        exit 0 ;;
    --untouched)
        if [ ! -f "$HERE/$PROJECT_NAME.xcodeproj/project.pbxproj" ] || [ ! -f "$STAMP" ]; then
            echo "check-project: no generated project with a stamp yet - nothing to compare"
            exit 0
        fi
        if untouched "$HERE" "$STAMP"; then
            echo "check-project: the project is as XcodeGen left it"
            exit 0
        fi
        echo "check-project: the project was changed after XcodeGen generated it (above)."
        echo "  Move the change into project.yml: the next generation would throw it away."
        exit 1 ;;
esac

if [ "${1:-}" = "--bite" ]; then
    # The stamp's bite: generated, stamped, then edited the way Xcode saves a setting.
    stamped="$(fresh)" || exit 2
    fingerprint "$stamped" > "$stamped.stamp"
    if ! untouched "$stamped" "$stamped.stamp" >/dev/null; then
        echo "check-project --bite: a project fresh from XcodeGen is red against its own stamp"
        rm -rf "$stamped" "$stamped.stamp"; exit 1
    fi
    perl -0pi -e 's/SWIFT_VERSION = 5\.0;/SWIFT_VERSION = 6.0;/' "$stamped/$PROJECT_NAME.xcodeproj/project.pbxproj"
    if untouched "$stamped" "$stamped.stamp" >/dev/null; then
        echo "check-project --bite: a project edited after its stamp passed - THE STAMP DOES NOT BITE"
        rm -rf "$stamped" "$stamped.stamp"; exit 1
    fi
    rm -rf "$stamped" "$stamped.stamp"
    echo "check-project --bite: a project edited after XcodeGen is red against its stamp, as it must be"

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
