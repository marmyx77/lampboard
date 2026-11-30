#!/usr/bin/env python3
"""Every key a control writes about a team is read by something (D220, D222).

Twenty-four controls of the team pages once wrote keys no code read. Three things
together keep another from being written, whatever the file it is written in:

  - the compiler: a key nothing reads is `internal(set)` in the Core, so no app, page,
    helper, alias or key path can set one. This script checks that the lock is there,
    that the Core's own writers are the ones listed, and that no text of an app tries;
  - the list, Contracts/team-keys.json: every key of the team types, with the code that
    reads it, the case that goes red when it stops, and, where it is read by lampd
    alone, the sentence said on a Mac that has none;
  - the pages, found by what they are: every Swift file of the apps that names a team
    type or holds a control. A control that writes a state nothing reads, or has an
    empty body, is a dead one anywhere, Settings and the phone included.

What it cannot see, because it reads words and runs nothing: whether a reader that is
there does anything (TeamKeysSuite drives every key through the engine for that, and
looks for what `seen` says); a control whose closure calls a function that does nothing;
a state read only to draw itself; a control in a file built from strings; a name of a
locked key spelled through an unrelated type.

Exit 0 all read, 1 a dead control or a key with no reader, 2 the sources could not be read.
"""
import collections, glob, json, os, re, sys

REGISTRY = "Contracts/team-keys.json"
CORE = "Sources/LampBoardCore/Teams"
STANDING = CORE + "/TeamStanding.swift"
APPS = ["Sources/LampBoardApp", "Sources/LampBoardMacSource", "Sources/LampBoardNodeLink", "Apps/iOS/Sources", "Apps/iOS/Widgets", "Apps/iOS/Shared"]
# Fewer than these is a tree that moved, not a tree with nothing in it.
EXPECTED = {"app files": 200, "team files": 6, "controls": 350, "states": 150}
RAW, HASHES = re.compile(r'#+"'), re.compile(r"#*")
PLAIN, RUN = re.compile(r'[^"/#]+'), re.compile(r'[^"\\]+')
TYPES = r"\b(TeamDraft|RoleSettings|TeamRole|TeamPackage|TeamWriter|TeamFolder|TeamsConfig|TeamFormat|TeamCatalog|NewProject|TeamStanding)\b"
BOUND = r"\b(?:text|selection|isOn|value|sources)\s*:\s*\$(?:\w+\.)*(\w+)\b(?!\.)"
CONTROL = r"\b(?:Button|Toggle|Picker|Menu|TextField|TextEditor|SecureField|Stepper|Slider|DatePicker|ColorPicker|NSButton|NSPopUpButton|NSSwitch|NavigationLink|Link|onTapGesture|swipeActions)\s*[({]"


def blank(text, strings=False):
    """The text with comments and what never compiles blanked, line breaks kept; with
    `strings`, the words inside string literals too (what is interpolated stays)."""
    out, i, n, line = [], 0, len(text), 0
    while i < n:
        plain = PLAIN.match(text, i)
        if plain:
            out.append(plain.group(0)); i = plain.end()
            continue
        two = text[i:i + 2]
        if two == "//":
            end = text.find("\n", i)
            end = n if end < 0 else end
            out.append(" " * (end - i)); i = end
        elif two == "/*":
            depth, j = 1, i + 2
            while j < n and depth:
                if text[j:j + 2] == "/*": depth, j = depth + 1, j + 2
                elif text[j:j + 2] == "*/": depth, j = depth - 1, j + 2
                else: j += 1
            out.append(re.sub(r"[^\n]", " ", text[i:j])); i = j
        elif text[i] == '"' or (text[i] == "#" and RAW.match(text, i)):
            hashes = HASHES.match(text, i).group(0)
            quote = '"""' if text.startswith('"""', i + len(hashes)) else '"'
            j, start = i + len(hashes) + len(quote), i
            piece = [text[start:j]]
            while j < n and not text.startswith(quote + hashes, j):
                if text.startswith("\\" + hashes + "(", j):
                    depth, k = 1, j + 2 + len(hashes)
                    while k < n and depth:
                        depth += (text[k] == "(") - (text[k] == ")")
                        k += 1
                    piece.append(text[j:k]); j = k
                elif text[j] == "\\" and not hashes:
                    piece.append("  " if strings else text[j:j + 2]); j += 2
                else:
                    run = RUN.match(text, j)
                    chunk = run.group(0) if run else text[j]
                    piece.append(re.sub(r"[^\n]", " ", chunk) if strings else chunk); j += len(chunk)
            piece.append(text[j:j + len(quote) + len(hashes)])
            out.append("".join(piece)); i = j + len(quote) + len(hashes)
        else:
            out.append(text[i]); i += 1
    result, off, stack = [], 0, []
    for l in "".join(out).split("\n"):
        mark = l.strip()
        if mark.startswith("#if"):
            stack.append(bool(re.match(r"#if\s+(false|0\b|!true)", mark)))
        elif mark.startswith("#else") and stack: stack[-1] = not stack[-1] if stack[-1] else False
        elif mark.startswith("#endif") and stack: stack.pop()
        result.append(" " * len(l) if any(stack) else l)
    return "\n".join(result)


def properties(code, name):
    """The stored `public var`s of a struct: name, and whether only the Core sets it."""
    start = re.search(r"public struct " + name + r"\b[^{]*\{", code)
    if not start: return None
    found, depth, i = {}, 1, start.end()
    for line in code[start.end():].split("\n"):
        if depth == 1:
            match = re.match(r"\s*public\s+(internal\(set\)\s+|private\(set\)\s+)?(var|let)\s+(\w+)\s*(:[^={]*)?(=[^{]*)?(\{)?", line)
            if match and not match.group(6): found[match.group(3)] = bool(match.group(1)) or match.group(2) == "let"
        depth += line.count("{") - line.count("}")
        if depth <= 0: break
    return found


def balanced(text, at):
    """The text from an opening bracket at `at` to its closing one."""
    pairs = {"(": ")", "{": "}", "[": "]"}
    depth, opening, closing = 0, text[at], pairs[text[at]]
    for i in range(at, len(text)):
        depth += (text[i] == opening) - (text[i] == closing)
        if depth == 0: return text[at + 1:i]
    return text[at + 1:]


def main():
    try:
        registry = json.load(open(REGISTRY, encoding="utf-8"))
        standing = blank(open(STANDING, encoding="utf-8").read())
        files = sorted(p for d in APPS for p in glob.glob(d + "/**/*.swift", recursive=True) if "/Vendor/" not in p)
        code = {}
        bare = {p: blank(open(p, encoding="utf-8").read(), strings=True) for p in files}
    except (OSError, ValueError, KeyError) as error:
        print(f"    {error}", file=sys.stderr)
        return 2
    keys, problems = registry["keys"], []
    def at(path, index): return f"{path}:{bare[path].count(chr(10), 0, index) + 1}"

    # 1 · the types: every key in the list, and locked when nothing reads it.
    locked, have = set(), {}
    for type_, path in registry["types"].items():
        have[type_] = properties(blank(open(path, encoding="utf-8").read()), type_) if os.path.exists(path) else None
        if not have[type_]:
            print(f"    {type_} is not in {path}", file=sys.stderr)
            return 2
        for name, lock in have[type_].items():
            key = keys.get(f"{type_}.{name}")
            if key is None: problems.append(f"{type_}.{name} is a key the list does not have: say what reads it")
            elif key["effect"] == "none" or key.get("app") is False:
                if key.get("inactive"): locked.add(name)
                if not lock and not key.get("kept"): problems.append(f"{type_}.{name} is read by nothing an app may set, and its setter is open: make it internal(set)")
        for key in keys:
            if key.startswith(type_ + ".") and key.split(".")[1] not in have[type_]: problems.append(f"{key} is in the list and no longer in {path}")
    # Names an app has of its own besides a team's.
    locked.discard("host")
    names = "|".join(sorted(locked))

    # 2 · the Core's own writers of a locked key are the listed ones.
    for path in sorted(glob.glob(CORE + "/*.swift")):
        for line in blank(open(path, encoding="utf-8").read(), strings=True).split("\n"):
            if re.search(r"\b(?:settings|s|team|draft|p|role|entry)\.(?:" + names + r")\s*(?:=(?!=)|\+=)", line) and re.sub(r'"[^"]*"', '""', line.strip()) not in registry["carries"]:
                problems.append(f"{path} writes a locked key and is not one of the list's carriers: {line.strip()}")
            if re.search(r"public\s+(?:mutating\s+)?(?:func|init|static func)\b[^\n]*\b(?:settings\s*:\s*RoleSettings\b|inout\s+RoleSettings)", line) and "TeamStanding" not in path:
                problems.append(f"{path} lets an app hand in a role's settings: {line.strip()}")

    # 3 · no file of an app that names a team tries to write one.
    teams = [p for p in files if re.search(TYPES, bare[p])]
    tries = [
        (r"\.(" + names + r")\s*(?:=(?!=)|[-+*/]=)", "sets"),
        (r"\$[\w.\[\]]*\.\s*(" + names + r")\b", "binds"),
        (r"\b(?:text|selection|isOn|value|sources)\s*:\s*\$?[\w.\[\]\s]*?settings\s*\.\s*(" + names + r")\b", "binds"),
        (r"\\[\w.]*\bsettings\.(" + names + r")\b", "holds a key path to"),
        (r"\binout\s+(RoleSettings)\b", "takes inout"),
        (r"\b(settings)\s*=(?!=)", "replaces"),
        (r"\b(?:RoleSettings|TeamRole|TeamPackage|TeamDraft|NewProject|Role)\(\s*[^()]*\b(settings|account|budget|fallback)\s*:", "hands in"),
    ]
    code = {p: blank(open(p, encoding="utf-8").read()) for p in teams}
    for path in teams:
        # A chain broken over lines is one chain: its line breaks move after it.
        text = re.sub(r"(\s+)(\.\w+)", lambda m: m.group(2) + re.sub(r"[^\n]", "", m.group(1)), bare[path])
        for pattern, what in tries:
            for match in re.finditer(pattern, text):
                start = text.rfind("\n", 0, match.start()) + 1
                line = text[start:text.find("\n", match.start())].strip()
                if what == "replaces" and re.search(r"\b(?:let|var)\s+$", text[start:match.start()]): continue
                if line in registry["others"]: continue
                problems.append(f"{at(path, match.start())} {what} a team's {match.group(1)}, which nothing reads: draw it not active, or name its reader")
        for match in re.finditer(r"\.lampboard\.yaml|TeamFormat\.sidecar|TeamWriter\.", code[path]):
            problems.append(f"{at(path, match.start())} writes a team's file by hand: the Core writes it")

    # 4 · a dead control, anywhere in an app.
    controls = states = 0
    words, bindings, throws = collections.Counter(), collections.Counter(), collections.Counter()
    for text in bare.values():
        words.update(re.findall(r"\w+", text))
        bindings.update(re.findall(BOUND, text))
        throws.update(re.findall(r"\b_\s*=\s*(?:\w+\.)*(\w+)\b", text))
    for path in files:
        text = bare[path]
        controls += len(re.findall(CONTROL, text))
        for match in re.finditer(r"\b(Button|onTapGesture|swipeActions)\s*(\([^(){}]*(?:\([^(){}]*\)[^(){}]*)*\))?\s*\{\s*(?:\}|_\s*=\s*\w+\s*\})", text):
            if "role: .cancel" not in match.group(0): problems.append(f"{at(path, match.start())} a control whose body is empty")
        for match in re.finditer(r"\baction\s*:\s*\{\s*\}|\.constant\(", text):
            around = text[max(0, match.start() - 160):match.start()]
            if re.search(CONTROL, around): problems.append(f"{at(path, match.start())} a control that does nothing: {match.group(0)}")
        for match in re.finditer(r"@(?:State|Published|AppStorage(?:\([^)]*\))?|SceneStorage(?:\([^)]*\))?)\s+(?:private(?:\(set\))?\s+|fileprivate\s+)*var\s+(\w+)", text):
            states += 1
            name = match.group(1)
            # A published one is read from other files too; a state from its own.
            if "@Published" in match.group(0) and "private" not in match.group(0):
                uses, bound, thrown = words[name] - 1, bindings[name], throws[name]
            else:
                uses = len(re.findall(r"\b" + name + r"\b", text)) - 1
                bound = re.findall(BOUND, text).count(name)
                thrown = len(re.findall(r"\b_\s*=\s*" + name + r"\b", text))
            dead = bound > 0 and uses <= bound + thrown
            if dead: problems.append(f"{at(path, match.start())} a control writes {name}, which nothing reads")

    # A setting kept and read by nothing but the pane that sets it.
    for path, panes in registry["preferences"].items():
        own = blank(open(path, encoding="utf-8").read(), strings=True)
        mine = [m.group(1) for m in re.finditer(r"\n    var (\w+)\s*[:=]", own)]
        rest = "\n".join(text for p, text in bare.items() if p != path and not re.search(panes, p))
        rest += "\n".join(blank(open(p, encoding="utf-8").read(), strings=True) for p in glob.glob("Sources/LampBoardCore/**/*.swift", recursive=True))
        read = collections.Counter(re.findall(r"\w+", rest))
        for name in mine:
            # Declared, and its key: once more in its own file is another preference reading it.
            if not read[name] and len(re.findall(r"(?<!Key\.)\b" + name + r"\b", own)) < 2:
                problems.append(f"{path}: {name} is kept, and nothing but its own settings reads it")

    # 5 · the readers the list names: live code, not thrown away, with a case that goes red.
    readers, cases = 0, {}
    for path in glob.glob("Sources/LampBoardTests/*.swift") + glob.glob("Sources/LampDTests/*.swift") + glob.glob("Sources/LampBoardE2E/*.swift"):
        for title in re.findall(r'TestCase\("((?:[^"\\]|\\.)*)"', blank(open(path, encoding="utf-8").read())): cases[title] = path
    for key, spec in sorted(keys.items()):
        if spec["effect"] == "none":
            if not spec.get("inactive") and not spec.get("kept"): problems.append(f"{key} has no reader and no reason")
            if spec.get("inactive") and not re.search(r"\bcase [^\n]*\b" + spec["inactive"] + r"\b", standing):
                problems.append(f"{key}: TeamStanding has no reason «{spec['inactive']}»")
            continue
        if not spec.get("reads"): problems.append(f"{key} says {spec['effect']} and names no reader")
        if spec.get("app") is not False and spec.get("case") not in cases:
            problems.append(f"{key}: no case «{spec.get('case')}» goes red when its reader stops")
        for path, snippet in spec.get("reads", []):
            readers += 1
            if not os.path.exists(path):
                problems.append(f"{key}: {path} is not there")
                continue
            live, quiet = blank(open(path, encoding="utf-8").read()), blank(open(path, encoding="utf-8").read(), strings=True)
            spots = [m.start() for m in re.finditer(re.escape(snippet), live)]
            # The same place read with the strings' words blanked: a snippet inside a string is gone there.
            alive = [s for s in spots if quiet[s:s + 4] == live[s:s + 4] and not re.search(r"(?:\b_\s*=\s*|if false\b[^\n]*)$", live[live.rfind("\n", 0, s) + 1:s])]
            if not alive: problems.append(f"{key}: its reader «{snippet}» is not in {path} any more, as code that runs")
            if spec["effect"] == "engine" and not path.startswith(("Sources/LampDKit/", "Sources/LampBoardCore/Registro/")):
                problems.append(f"{key}: {path} is not the engine")
        if spec["effect"] == "engine" and not spec.get("seen"):
            problems.append(f"{key}: what the engine is seen to do with it is not said (seen)")
        # Read by lampd alone: the Mac that has none says what its control does there.
        if spec["effect"] == "engine" and spec.get("app") is not False:
            mac = spec.get("mac")
            if not mac or not re.search(r"enum ThisMac\b.*?case [^\n]*\b" + str(mac) + r"\b", standing, re.S):
                problems.append(f"{key} is read by lampd alone, and nothing is said on a Mac that has none (TeamStanding.ThisMac)")
            elif not re.search(r"ThisMac\." + mac + r"\.sentence", standing + "".join(code[p] for p in teams)):
                problems.append(f"{key}: what is said on a Mac (ThisMac.{mac}) is drawn nowhere")
    said = {spec.get("inactive") for spec in keys.values()} | set(registry["shown"])
    for block in re.findall(r"enum Inactive\b.*?public func", standing, re.S)[:1]:
        for case in re.findall(r"case ([a-z, ]+)\n", block):
            for name in case.split(","):
                if name.strip() not in said: problems.append(f"TeamStanding.Inactive.{name.strip()} belongs to no key")

    seen = {"app files": len(files), "team files": len(teams), "controls": controls, "states": states}
    print(f"    {len(files)} app files read, {len(teams)} name a team; {controls} controls, {states} states; "
          f"{len(keys)} keys, {len(locked)} locked names, {readers} readers found in the code", file=sys.stderr)
    for what, least in EXPECTED.items():
        if seen[what] < least:
            print(f"    expected at least {least} {what}: the tree or the reading of it moved", file=sys.stderr)
            return 2
    for problem in sorted(set(problems)):
        print(f"    {problem}", file=sys.stderr)
    return 1 if problems else 0


sys.exit(main())
