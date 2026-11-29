#!/usr/bin/env python3
"""Every key a control of the team pages writes is read by something (D220).

Twenty-four controls of those pages once wrote keys no code read. This holds
three lists together: the keys the pages write (found in their source: a binding,
an assignment), the keys the types have, and Contracts/team-keys.json, which says
of each key what reads it, or that nothing does and why. It fails when

  - a control writes a key the list does not have, or one the list says nothing reads;
  - the reader the list names is not in the code any more, outside comments;
  - a type has a key the list does not, or the list has one the type lost;
  - a reason shown for a setting (`TeamStanding.Inactive`) belongs to no key.

Exit 0 all read, 1 a key with no reader, 2 the sources could not be read.
"""
import json, os, re, sys

REGISTRY = "Contracts/team-keys.json"
STANDING = "Sources/LampBoardCore/Teams/TeamStanding.swift"
# Fewer writes than this is a page that moved, not a page that writes nothing.
EXPECTED_WRITES = 12
CONTROL = re.compile(r"\b(?:text|selection|isOn)\s*:\s*\$?([A-Za-z_][\w.]*(?:\[[^\]]*\][\w.]*)*)")
DOLLAR = re.compile(r"\$([A-Za-z_]\w*(?:\.\w+)+)")
ASSIGN = re.compile(r"([A-Za-z_]\w*\??(?:(?:\[[^\]]*\])?\??\.\w+)+)\s*(?:=(?!=)|\+=)")
MUTATE = re.compile(r"([A-Za-z_]\w*(?:\.\w+)*?)\.(roles)\.append\(|([A-Za-z_]\w*(?:\.\w+)*)\.(add)Role\(name:")


def code(path):
    """The file's lines with comments left out."""
    return [re.sub(r"(^|\s)//.*$", "", line) for line in open(path, encoding="utf-8").read().split("\n")]


def properties(path, name):
    """The stored `public var`s of a struct."""
    text = "\n".join(code(path))
    start = re.search(r"public struct " + name + r"\b[^{]*\{", text)
    if not start: return None
    depth, i = 1, start.end()
    body = []
    while depth and i < len(text):
        c = text[i]
        depth += (c == "{") - (c == "}")
        if depth == 1: body.append(c)
        i += 1
    # At depth one a computed property has lost its braces, and stands with a type and no value.
    found = []
    for match in re.finditer(r"public var (\w+)\s*(:\s*[^=\n{]+)?(=[^\n]*)?", "".join(body)):
        after = text[start.end():i]
        if re.search(r"public var " + match.group(1) + r"\s*:[^=\n]*\{", after): continue
        found.append(match.group(1))
    return found


def main():
    try:
        registry = json.load(open(REGISTRY, encoding="utf-8"))
        pages = {path: code(path) for path in registry["pages"] + [registry["writer"]]}
        standing = open(STANDING, encoding="utf-8").read()
    except (OSError, ValueError, KeyError) as error:
        print(f"    {error}", file=sys.stderr)
        return 2
    keys, types, problems = registry["keys"], registry["types"], []
    names = {}
    for type_, spec in types.items():
        have = properties(spec["file"], type_) if os.path.exists(spec["file"]) else None
        if not have:
            print(f"    {type_} is not in {spec['file']}", file=sys.stderr)
            return 2
        for name in have:
            names.setdefault(name, set()).add(type_)
            if f"{type_}.{name}" not in keys: problems.append(f"{type_}.{name} is a key the list does not have: say what reads it")
        for key in keys:
            if key.startswith(type_ + ".") and key.split(".")[1] not in have: problems.append(f"{key} is in the list and no longer in {spec['file']}")

    # What the pages write.
    written = {}
    def note(path, number, expression):
        expression = re.sub(r"\[[^\]]*\]", "[]", expression).replace("?", "").replace("self.", "").replace(".wrappedValue", "")
        parts = expression.split(".")
        root, name = ".".join(parts[:-1]), parts[-1]
        if not root: return
        last = root.split(".")[-1]
        owner = next((t for t, spec in types.items() if last in spec["roots"] or root in spec["roots"]), None)
        if owner is None:
            return
        key = f"{owner}.{name}"
        # A value carried from a file or a proposal as it was, not chosen by a control.
        if registry["carried"].get(key, "\0") in pages[path][number - 1]: return
        if f"{path}:{number}" not in written.setdefault(key, []): written[key].append(f"{path}:{number}")
    for path, lines in pages.items():
        for number, line in enumerate(lines, 1):
            for pattern in (DOLLAR, ASSIGN) + ((CONTROL,) if path != registry["writer"] else ()):
                for match in pattern.finditer(line):
                    note(path, number, match.group(1))
            for match in MUTATE.finditer(line):
                note(path, number, (match.group(1) or match.group(3)) + ".roles")
    for key, where in sorted((key, where) for key, places in written.items() for where in places):
        if key not in keys: problems.append(f"{where} writes {key}, which the list does not have: nothing is known to read it")
        elif keys[key]["effect"] == "none": problems.append(f"{where} writes {key}, which nothing reads: draw it not active, or name its reader")

    # The readers the list names.
    readers = 0
    for key, spec in sorted(keys.items()):
        if spec["effect"] == "none":
            if not spec.get("inactive") and not spec.get("kept"): problems.append(f"{key} has no reader and no reason")
            if spec.get("inactive") and not re.search(r"\bcase [^\n]*\b" + spec["inactive"] + r"\b", standing):
                problems.append(f"{key}: TeamStanding has no reason «{spec['inactive']}»")
            continue
        if not spec.get("reads"): problems.append(f"{key} says {spec['effect']} and names no reader")
        for path, snippet in spec.get("reads", []):
            readers += 1
            if path in registry["pages"]: problems.append(f"{key}: {path} draws the page, it reads nothing")
            elif spec["effect"] == "engine" and not path.startswith(("Sources/LampDKit/", "Sources/LampBoardCore/Registro/")):
                problems.append(f"{key}: {path} is not the engine")
            elif not os.path.exists(path) or snippet not in "\n".join(code(path)):
                problems.append(f"{key}: its reader «{snippet}» is not in {path} any more")
    said = {spec.get("inactive") for spec in keys.values()} | set(registry["shown"])
    for block in re.findall(r"enum Inactive\b.*?\n\n", standing, re.S)[:1]:
        for case in re.findall(r"case ([a-z, ]+)\n", block):
            for name in case.split(","):
                if name.strip() not in said: problems.append(f"TeamStanding.Inactive.{name.strip()} belongs to no key")

    print(f"    {len(written)} keys written by {len(pages)} files, {len(keys)} known, {readers} readers found in the code", file=sys.stderr)
    if len(written) < EXPECTED_WRITES:
        print(f"    expected at least {EXPECTED_WRITES} written keys: the pages or the reading of them moved", file=sys.stderr)
        return 2
    for problem in problems:
        print(f"    {problem}", file=sys.stderr)
    if os.environ.get("TEAM_KEYS_LIST"):
        for key, where in sorted(written.items()): print(f"{key}\t{keys.get(key, {}).get('effect')}\t{' '.join(where)}")
    return 1 if problems else 0


sys.exit(main())
