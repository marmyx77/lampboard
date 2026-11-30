#!/bin/bash
# ours.sh <branch> <Work|RunOnly|Agents|Catalog|Requests> <tree>: a tree of <branch> with the judge as one more executable in it, to build with
# whatever builds there. Nothing of the branch is touched.
set -euo pipefail
B=$1 PART=$2 T=$3 H=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$T"; git -C "$(git -C "$H" rev-parse --show-toplevel)" archive "$B" | tar -xi -C "$T"
mkdir -p "$T/Sources/Judge"; rm -f "$T"/Sources/Judge/*.swift; cp "$H/swift/Common.swift" "$H/swift/$PART.swift" "$T/Sources/Judge/"
case $PART in Work) cp "$H/swift/Run.swift" "$T/Sources/Judge/";; RunOnly) cp "$H/swift/Run.swift" "$T/Sources/Judge/";; esac
python3 - "$T/Package.swift" <<'PY'
import sys
p=sys.argv[1];s=open(p).read()
if 'name: "Judge"' not in s:
    mark='        .executableTarget(\n            name: "LampBoardTests",'
    assert mark in s, 'where to add the judge'
    open(p,'w').write(s.replace(mark,'        .executableTarget(name: "Judge", dependencies: ["LampBoardCore"], swiftSettings: [.swiftLanguageMode(.v5)]),\n'+mark,1))
PY
cd "$T"; [ -d .git ] || git init -q; git add -A
