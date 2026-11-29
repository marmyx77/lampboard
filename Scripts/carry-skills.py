#!/usr/bin/env python3
"""Writes Sources/LampBoardCore/Catalog/CarriedSkills.swift from Tests/skills.

The skills are carried in the program, because lampd is one static binary with no
resources beside it. CatalogSuite compares the two, so this is run after an edit.
"""
import os, sys
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FROM, TO = ROOT + "/Tests/skills", ROOT + "/Sources/LampBoardCore/Catalog/CarriedSkills.swift"
files = sorted(os.path.relpath(os.path.join(d, f), FROM) for d, _, fs in os.walk(FROM + "/catalog") for f in fs)
if not files: sys.exit("no skill found in Tests/skills: nothing written")
out = ['''// Skills adapted from Paperclip's catalog (packages/skills-catalog/catalog at dadbc495, MIT,
// Copyright (c) 2025 Paperclip AI; see Tests/skills/README.md and Ported/PAPERCLIP.md).
// Written by Scripts/carry-skills.py from Tests/skills; CatalogSuite fails when they differ.
import Foundation

/// The skills LampBoard carries: the ones its team templates cite, by the path of each file.
public enum CarriedSkills {

    public static let files: [String: String] = [''']
for path in files:
    text = open(FROM + "/" + path, encoding="utf-8").read()
    if '"""##' in text: sys.exit(path + " has the delimiter in it")
    body = "\n".join(("        " + line) if line else "" for line in text.split("\n")[:-1])
    out.append(f'        "{path}": ##"""\n{body}\n\n        """##,')
out.append("    ]\n}\n")
open(TO, "w", encoding="utf-8").write("\n".join(out))
print(f"{len(files)} files")
