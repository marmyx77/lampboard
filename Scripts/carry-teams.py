#!/usr/bin/env python3
"""Writes the templates of Sources/LampBoardCore/Teams/TeamCatalog.swift from Tests/teams.

The teams are carried in the program, because lampd is one static binary with no
resources beside it. TeamSheetsSuite compares the two, so this is run after an edit.
"""
import json, os, sys
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FROM, TO = ROOT + "/Tests/teams", ROOT + "/Sources/LampBoardCore/Teams/TeamCatalog.swift"
START, END = "    public static let templates: [Template] = [\n", "    ]\n\n    public static func template("
source = open(TO, encoding="utf-8").read()
if source.count(START) != 1 or source.count(END) != 1: sys.exit("TeamCatalog.swift is not as this script knows it: nothing written")
out = []
for team in sorted(t for t in os.listdir(FROM) if os.path.isdir(FROM + "/" + t)):
    files = sorted(os.path.relpath(os.path.join(d, f), FROM + "/" + team) for d, _, fs in os.walk(FROM + "/" + team) for f in fs)
    out.append(f'        Template(slug: "{team}", files: [\n')
    for path in files:
        text = open(f"{FROM}/{team}/{path}", encoding="utf-8").read()
        if "\\(" in text: sys.exit(path + " has an interpolation in it")
        out.append(f"            {json.dumps(path)}: {json.dumps(text, ensure_ascii=False)},\n")
    out.append("        ]),\n")
if not out: sys.exit("no team found in Tests/teams: nothing written")
head, rest = source.split(START)
open(TO, "w", encoding="utf-8").write(head + START + "".join(out) + END + rest.split(END)[1])
print(f"{len(out)} lines")
