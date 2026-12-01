#!/usr/bin/env python3
"""The register of what LampBoard took from Paperclip, refused, or left for later.

Ported/paperclip/register.jsonl: a first line about the register itself, then one line
per behaviour. docs/06-working-here.md says how it is used; D280 why it is so.

  paperclip-register.py check            the gate (Scripts/check-docs.sh runs it)
  paperclip-register.py scan [--row ID]  fill the lines from the `// theirs:` comments
                                         and the attribution headers of this tree
  paperclip-register.py line ID ...      write one line by hand (see line --help)
  paperclip-register.py arrived          drop the «on» marks of what has arrived
  paperclip-register.py table            write Ported/PAPERCLIP.md again
  paperclip-register.py count            how much is traced

It reads the tree and nothing else: no network, no mirror, no Git. The hashes are the
watch's to check (Scripts/upstream-watch/watch.mjs verify), which needs a mirror.
"""
import argparse
import collections
import hashlib
import json
import os
import re
import subprocess
import sys

REGISTER = "Ported/paperclip/register.jsonl"
TABLE = "Ported/PAPERCLIP.md"
STATES = {"to do", "delivered", "engine-only", "blocked", "not-verifiable", "refused", "ask"}
HOWS = {"ported", "adapted", "rewritten", "ours", "not-taken", "later"}
BECAME = {"same", "adapted", "not-ported", "wrong-for-one", "later", "unknown"}
NEEDS_WHY = {"not-ported", "wrong-for-one"}
BUILT = {"delivered", "engine-only"}
SEP = " › "
DECLARES = r"\b(?:struct|class|enum|actor|protocol|extension|func|var|let|typealias|case)\s+`?"
TESTS = ("Sources/LampBoardTests/", "Sources/LampDTests/", "Sources/LampBoardE2E/", "Sources/LampMacTests/", "Apps/iOS/Tests/")
THEIRS = re.compile(r"//\s*theirs(?P<adapted>\s*\(adapted\))?:\s*(?P<path>[\w./-]+\.(?:test|spec)\.(?:tsx?|mjs|js))" + SEP + r"(?P<title>.+?)\s*$")
THEIR_DECLARATION = re.compile(r"//+\s*theirs:\s*(?P<path>[\w./-]+)#(?P<decl>.+?)\s+at\s+[0-9a-f]{7,}")
NAMES_A_CASE_FILE = re.compile(r"\b[\w-]+\.(?:test|spec)\.tsx?\b")


# ── reading and writing ─────────────────────────────────────────────────────────

def read_register(path=REGISTER):
    with open(path, encoding="utf-8") as handle:
        rows = [json.loads(line) for line in handle if line.strip()]
    return rows[0], rows[1:]


MASK = "•••"


def masker(prints="Scripts/private-names.sha256"):
    """A word of the private list never enters the register, not even in a path or a
    title of theirs: three dots stand for it, and the watch finds the one name in the
    mirror that fits. The rule for what a word is, is the gate's in check-docs.sh."""
    try:
        with open(prints, encoding="utf-8") as handle:
            rows = handle.read().splitlines()
    except OSError:
        return lambda text: text
    salt = next((r.split("salt:", 1)[1].strip() for r in rows if r.startswith("# salt:")), "")
    known = {r.strip() for r in rows if re.fullmatch(r"[0-9a-f]{64}", r.strip())}
    private = {}

    def is_private(word):
        if word not in private:
            private[word] = hashlib.sha256((salt + word.lower()).encode()).hexdigest() in known
        return private[word]

    def word_masked(match):
        if is_private(match[0]):
            return MASK
        return re.sub(r"[A-Z]?[a-z0-9]+|[A-Z]+(?![a-z])", lambda m: MASK if is_private(m[0]) else m[0], match[0])

    return lambda text: re.sub(r"[A-Za-z0-9]+", word_masked, text)


def masked(value, mask):
    if isinstance(value, str):
        return mask(value)
    if isinstance(value, list):
        return [masked(v, mask) for v in value]
    if isinstance(value, dict):
        return {k: masked(v, mask) for k, v in value.items()}
    return value


def write_register(head, lines, path=REGISTER):
    mask = masker()
    text = "".join(json.dumps(masked(row, mask), ensure_ascii=False, separators=(",", ":")) + "\n" for row in [head, *lines])
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text)


_texts = {}


def text_of(path):
    if path not in _texts:
        try:
            with open(path, encoding="utf-8") as handle:
                _texts[path] = handle.read()
        except (FileNotFoundError, IsADirectoryError):
            _texts[path] = None
    return _texts[path]


def declared(path, symbol):
    text = text_of(path)
    if text is None:
        return False
    return symbol == "*" or re.search(DECLARES + re.escape(symbol.split(".")[-1]) + r"\b", text) is not None


def case_exists(reference):
    path, _, title = reference.partition(SEP)
    text = text_of(path)
    return text is not None and f'"{title}"' in text


def tracked(*folders):
    out = subprocess.run(["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", *folders], capture_output=True, text=True, check=True).stdout
    return [f for f in out.split("\0") if f and os.path.exists(f)]


def cases_of(line):
    for group in line["cases"]:
        for case in group["of"]:
            yield group["file"], case


def plain(title):
    """A title as it is compared: a name that may not be written is one mark, whichever
    way it was left out (three dots, an ellipsis, «that adapter»)."""
    return re.sub(r"\[that adapter\]|…|•••|\bPAPERCLIP_", "~", re.sub(r"\s+", " ", title)).strip()


def find_title(index, file, titles):
    """What the index holds for a title of theirs, longest reading first; or for the one
    title of that file whose last words it has, when a describe was left out or is another."""
    for title in reversed(titles):
        if (file, plain(title)) in index:
            return index[(file, plain(title))]
    for title in reversed(titles):
        last = plain(title).split(SEP)[-1]
        ends = [key for key in index if key[0] == file and key[1].split(SEP)[-1] == last]
        if len(ends) == 1:
            return index[ends[0]]
    return None


# ── the gate ────────────────────────────────────────────────────────────────────

def problems_of_shape(head, lines):
    out = []
    ids = [line["id"] for line in lines]
    out += [f"two lines are {i}" for i, n in collections.Counter(ids).items() if n > 1]
    if len(ids) != head["rows"]:
        out.append(f"the register says {head['rows']} behaviours and has {len(ids)}: a line is gone or was added without the count")
    for line in lines:
        i = line["id"]
        if line.get("state") not in STATES:
            out.append(f"{i}: the state is «{line.get('state')}», not one of {sorted(STATES)}")
        if line.get("how") not in HOWS:
            out.append(f"{i}: how is «{line.get('how')}», not one of {sorted(HOWS)}")
        if line.get("how") in {"not-taken", "ours", "later"} and not line.get("why"):
            out.append(f"{i}: {line['how']}, and no word says why")
        if line.get("state") in BUILT and line.get("how") in {"later", "not-taken"}:
            out.append(f"{i}: {line['state']} and how is still «{line['how']}»")
        if not line.get("theirs"):
            out.append(f"{i}: hooked to nothing of theirs, so nothing would say when it changes")
        for hook in line.get("theirs", []):
            if not (hook.get("hash") or hook.get("parts")):
                out.append(f"{i}: {hook['path']}#{hook['decl']} has no hash")
        if not line.get("baseline") or not line.get("lastLooked"):
            out.append(f"{i}: no baseline, or never looked at")
        for file, case in cases_of(line):
            where = f"{i}: {os.path.basename(file)}{SEP}{case['title'][:60]}"
            if case.get("became") not in BECAME:
                out.append(f"{where}: what became of it is «{case.get('became', '')}»: a disposition is empty")
            elif case["became"] in NEEDS_WHY and not case.get("why"):
                out.append(f"{where}: {case['became']}, and no word says why")
            elif case["became"] in {"same", "adapted"} and not case.get("ours"):
                out.append(f"{where}: {case['became']}, and no case of ours is named")
            if not case.get("hash"):
                out.append(f"{where}: no hash")
    return out


def problems_of_ours(head, lines):
    """What a line names of ours is there; or its line says which lane brings it."""
    out, waiting = [], 0
    lanes = set(head.get("lanes", []))
    for line in lines:
        missing = [f"{o['path']}#{o['symbol']}" for o in line["ours"] if not declared(o["path"], o["symbol"])]
        missing += [ref for _, case in cases_of(line) for ref in case.get("ours", []) if not case_exists(ref)]
        on = set(line.get("on", []))
        if on - lanes:
            out.append(f"{line['id']}: waits for {sorted(on - lanes)}, which the register's first line does not list as a lane still out")
        if on and not missing:
            out.append(f"{line['id']}: waits for {sorted(on)}, and all it names is here: run Scripts/paperclip-register.py arrived")
        if not on:
            out += [f"{line['id']}: {m} is gone" for m in missing]
        waiting += len(missing) if on else 0
        if line["state"] in BUILT and not line["ours"] and not any(c.get("ours") for _, c in cases_of(line)):
            out.append(f"{line['id']}: {line['state']}, and no symbol and no case of ours is named")
    return out, waiting


def ported_files():
    return [f for f in tracked("Sources", "Apps", "Scripts") if f.endswith((".swift", ".py"))
            and not f.startswith(TESTS) and f != "Scripts/paperclip-register.py"
            and re.search(r"Ported from Paperclip|rules are Paperclip|[Ff]ollows Paperclip|Copyright \(c\) 2025 Paperclip", (text_of(f) or "")[:4000])]


def named_cases():
    """(swift file, its case, their file, their title, adapted) for each `// theirs:` line.
    Their file and title as the register writes them: a private word is its mark (the
    one place it may be spelled out is its own agent's files, check-docs.sh)."""
    mask = masker()
    for path in tracked("Sources", "Apps"):
        if not path.startswith(TESTS) or not path.endswith(".swift"):
            continue
        for path_, ours, file, titles, adapted in theirs_lines(path, text_of(path)):
            yield path_, ours, mask(file), [mask(title) for title in titles], adapted


CASE_START = re.compile(r'^\s{4,16}\w+\("((?:[^"\\]|\\.)*)"')


def theirs_lines(path, text):
    """A `// theirs:` line belongs to the case it stands above, or is inside."""
    pending, current = [], None
    rows = text.split("\n")
    for number, row in enumerate(rows):
        start = CASE_START.match(row)
        if start and "{" in row and not row.lstrip().startswith("t."):
            current = start.group(1)
            for found in pending:
                yield (path, current, *found)
            pending = []
            continue
        match = THEIRS.search(row)
        if not match:
            continue
        # A long title goes on in the comment's next lines.
        titles = [match["title"]]
        for row_after in rows[number + 1:number + 4]:
            more = re.match(r"\s*//\s?(?!/)(.*\S)\s*$", row_after)
            if not more or "theirs:" in row_after:
                break
            titles.append(f"{titles[-1]} {more[1].strip()}")
        found = (match["path"], titles, bool(match["adapted"]))
        following = next((r for r in rows[number + 1:] if r.strip() and not r.lstrip().startswith("//")), "")
        if CASE_START.match(following) or current is None:
            pending.append(found)
        else:
            yield (path, current, *found)


def problems_of_tree(head, lines):
    out = []
    taken = {o["path"] for line in lines for o in line["ours"]}
    out += [f"{f} says it comes from Paperclip and no line of the register names it" for f in ported_files() if f not in taken]
    by_title = collections.defaultdict(set)
    case_files = set()
    for line in lines:
        for file, case in cases_of(line):
            # A row of a table, named by the title it runs under, is its table's case.
            for title in [case["title"], *case.get("rows", [])]:
                by_title[(file, plain(title))].update(case.get("ours", []))
            case_files.update(ref.partition(SEP)[0] for ref in case.get("ours", []))
    for path, ours, file, titles, _ in named_cases():
        refs, title = find_title(by_title, file, titles), titles[0]
        if refs is None:
            out.append(f"{path}: «{ours[:50]}» names {file}{SEP}{title[:60]}, which is in no line of the register")
        elif f"{path}{SEP}{ours}" not in refs:
            out.append(f"{path}: «{ours[:50]}» ports {os.path.basename(file)}{SEP}{title[:50]}, and the register does not say so")
    for path in tracked("Sources", "Apps"):
        if path.startswith(TESTS) and path.endswith(".swift") and path not in case_files and NAMES_A_CASE_FILE.search(text_of(path) or ""):
            out.append(f"{path} names a case file of theirs and no line of the register names it")
    ids = {line["id"] for line in lines}
    for path in tracked("Sources", "Apps"):
        if path.endswith(".swift"):
            said = " ".join(re.findall(r"//(.*)", text_of(path) or ""))
            for row in set(re.findall(r"(?<![\w\[-])[ATE]-[A-Z]\d{1,2}\b(?!-)", said)) - ids:
                if row[:3] + str(int(row[3:])) in ids or f"{row[:3]}{int(row[3:]):02d}" in ids:
                    continue
                out.append(f"{path} speaks of {row}, which has no line in the register")
    return out


def problems_of_ledger(lines, path):
    """A row said delivered, in the ledger the lanes write, has a line that says so too."""
    last = {}
    with open(path, encoding="utf-8") as handle:
        for row in handle:
            if row.strip():
                row = json.loads(row)
                # A screen with no road behind it says nothing of the behaviour.
                if row["state"] in STATES:
                    last[row["row"]] = row
    known = {line["id"]: line for line in lines}
    out = []
    for row, said in last.items():
        if not re.match(r"[ATE]-", row):
            continue
        if said["state"] in BUILT and known.get(row, {}).get("state") not in BUILT:
            out.append(f"{row} is {said['state']} and its line says «{known.get(row, {}).get('state', 'nothing: there is no line')}»")
    return out


def check(_):
    try:
        head, lines = read_register()
    except (OSError, ValueError) as error:
        print(f"    {REGISTER} cannot be read: {error}")
        return 1
    shape = problems_of_shape(head, lines)
    ours, waiting = problems_of_ours(head, lines)
    out = shape + ours + problems_of_tree(head, lines)
    if not os.environ.get("PAPERCLIP_NO_TABLE") and table_text(lines) != text_of(TABLE):
        out.append(f"{TABLE} is not what the register says: run Scripts/paperclip-register.py table")
    ledger = os.environ.get("LAMPBOARD_PARITY_LEDGER")
    if ledger and os.path.exists(ledger):
        out += problems_of_ledger(lines, ledger)
    for problem in out[:40]:
        print(f"    {problem}")
    if len(out) > 40:
        print(f"    and {len(out) - 40} more")
    if out:
        return 1
    cases = sum(1 for line in lines for _ in cases_of(line))
    files, named = len(ported_files()), sum(1 for _ in named_cases())
    print(f"    {len(lines)} behaviours, {cases} of their cases, {files} ported files, {named} cases naming theirs; {waiting} names wait for a lane")
    print(f"    ledger: {'looked' if ledger and os.path.exists(ledger) else 'not looked'}. hashes: " + hashes())
    return 1 if HASHES_BAD else 0


HASHES_BAD = []


def hashes():
    mirror = os.environ.get("PAPERCLIP_MIRROR")
    if not mirror:
        return "not looked (PAPERCLIP_MIRROR is not set)"
    run = subprocess.run(["node", "Scripts/upstream-watch/watch.mjs", "verify", "--mirror", mirror], capture_output=True, text=True)
    said = (run.stdout + run.stderr).strip()
    if run.returncode == 0:
        return said.splitlines()[-1]
    if run.returncode == 1:
        HASHES_BAD.append(said)
        return "do not match the baseline\n" + "\n".join("    " + row for row in said.splitlines()[:20])
    return "not looked: " + (said.splitlines() or ["the watch did not run"])[-1]


# ── filling it ──────────────────────────────────────────────────────────────────

def scan(args):
    """The `// theirs:` comments and the headers of this tree, into the lines."""
    head, lines = read_register()
    index = collections.defaultdict(list)
    for line in lines:
        for file, case in cases_of(line):
            for title in [case["title"], *case.get("rows", [])]:
                index[(file, plain(title))].append((line, case))
    written, lost = 0, []
    for path, ours, file, titles, adapted in named_cases():
        hits, title = find_title(index, file, titles), titles[-1]
        if not hits:
            lost.append(f"{path}: {file}{SEP}{title}")
            continue
        for line, case in hits:
            if args.row and line["id"] != args.row:
                continue
            reference = f"{path}{SEP}{ours}"
            if reference in case.get("ours", []):
                continue
            case["ours"] = sorted([*case.get("ours", []), reference])
            case["became"] = "adapted" if adapted or case["class"] != "P" else "same"
            case.pop("why", None)
            written += 1
    by_id = {line["id"]: line for line in lines}
    named = {o["path"] for line in lines for o in line["ours"]}
    for path in ported_files():
        if path in named:
            continue
        rows = [r for r in dict.fromkeys(re.findall(r"\b[ATE]-[A-Z]\d{1,2}\b", text_of(path))) if r in by_id]
        rows = rows or rows_by_declaration(lines, text_of(path))
        symbol = re.search(r"^(?:public\s+|final\s+|package\s+)*(?:struct|class|enum|actor|protocol|extension)\s+(\w+)", text_of(path), re.M)
        if not rows or not symbol:
            lost.append(f"{path}: which behaviour is it? paperclip-register.py line ID --ours {path}#Symbol")
            continue
        for row in rows:
            by_id[row]["ours"].append({"path": path, "symbol": symbol[1]})
            written += 1
    write_register(head, lines)
    print(f"{written} written")
    for row in lost:
        print(f"  not placed: {row}")
    return 1 if lost else 0


def rows_by_declaration(lines, text):
    names = {(m["path"], m["decl"]) for m in THEIR_DECLARATION.finditer(text)}
    return [line["id"] for line in lines if any((h["path"], h["decl"]) in names for h in line["theirs"])]


def line_command(args):
    """One line by hand: the state, the how, our symbols, what became of their cases."""
    head, lines = read_register()
    line = next((l for l in lines if l["id"] == args.id), None)
    if line is None:
        print(f"no line {args.id}: a behaviour is added with --words, and the first line's count goes up")
        if not args.words:
            return 1
        line = {"id": args.id, "words": args.words, "state": "to do", "how": "later", "why": "new", "theirs": [], "cases": [],
                "ours": [], "baseline": head["baseline"][:8], "lastLooked": head["baseline"][:8]}
        lines.append(line)
        head["rows"] += 1
    for key in ("state", "how", "why"):
        if getattr(args, key):
            line[key] = getattr(args, key)
    if line["how"] in {"ported", "adapted", "rewritten"} and line.get("why", "").startswith("not built"):
        line.pop("why")
    for reference in args.ours:
        path, _, symbol = reference.partition("#")
        if not declared(path, symbol or "*"):
            print(f"{reference}: not here")
            return 1
        if {"path": path, "symbol": symbol or "*"} not in line["ours"]:
            line["ours"].append({"path": path, "symbol": symbol or "*"})
    if args.decision:
        line["decision"] = sorted({*line.get("decision", []), *args.decision})
    for spec in args.new_case:
        if not add_case(line, spec):
            return 1
    for spec in args.case:
        if not set_case(line, spec):
            return 1
    for spec in args.theirs:
        hook = hash_of(spec)
        if hook is None:
            return 1
        line["theirs"] = [h for h in line["theirs"] if (h["path"], h["decl"]) != (hook["path"], hook["decl"])] + [hook]
    write_register(head, lines)
    print(f"{args.id}: written")
    return 0


def add_case(line, spec):
    """A case of theirs the parity list had not: «file › describe › title», hashed on the mirror."""
    mirror = os.environ.get("PAPERCLIP_MIRROR")
    if not mirror:
        print("PAPERCLIP_MIRROR is not set: a case needs its hash")
        return False
    run = subprocess.run(["node", "Scripts/upstream-watch/watch.mjs", "case", "--mirror", mirror, spec], capture_output=True, text=True)
    if run.returncode != 0:
        print((run.stdout + run.stderr).strip())
        return False
    found = json.loads(run.stdout)
    file = found.pop("file")
    if any(f == file and c["title"] == found["title"] for f, c in cases_of(line)):
        return True
    case = {**found, "class": "A", "became": "later"}
    group = next((g for g in line["cases"] if g["file"] == file), None)
    if group:
        group["of"].append(case)
    else:
        line["cases"].append({"file": file, "of": [case]})
    return True


def set_case(line, spec):
    """«their file or title part = became [= path › our case | why]»"""
    parts = [p.strip() for p in spec.split(" = ")]
    if len(parts) < 2 or parts[1] not in BECAME:
        print(f"«{spec}»: their title = {'|'.join(sorted(BECAME))} = our path › case, or why")
        return False
    hits = [c for f, c in cases_of(line) if parts[0] in (c["title"], f + SEP + c["title"])] or \
           [c for f, c in cases_of(line) if parts[0] in f + SEP + c["title"]]
    if len(hits) != 1:
        print(f"«{parts[0]}» is {len(hits)} of its cases")
        return False
    case = hits[0]
    case["became"] = parts[1]
    case.pop("why", None)
    if parts[1] in {"same", "adapted"}:
        if len(parts) < 3 or not case_exists(parts[2]):
            print(f"«{spec}»: no such case of ours")
            return False
        case["ours"] = sorted({*case.get("ours", []), parts[2]})
    else:
        case.pop("ours", None)
        if len(parts) > 2:
            case["why"] = parts[2]
    return True


def hash_of(spec):
    mirror = os.environ.get("PAPERCLIP_MIRROR")
    if not mirror:
        print("PAPERCLIP_MIRROR is not set: a hook needs its hash (any clone with the baseline in it does)")
        return None
    run = subprocess.run(["node", "Scripts/upstream-watch/watch.mjs", "hash", "--mirror", mirror, spec], capture_output=True, text=True)
    if run.returncode != 0:
        print((run.stdout + run.stderr).strip())
        return None
    return json.loads(run.stdout)


def arrived(_):
    head, lines = read_register()
    done = 0
    for line in lines:
        if not line.get("on"):
            continue
        if all(declared(o["path"], o["symbol"]) for o in line["ours"]) and all(case_exists(r) for _, c in cases_of(line) for r in c.get("ours", [])):
            line.pop("on")
            done += 1
    out = {lane for line in lines for lane in line.get("on", [])}
    head["lanes"] = [lane for lane in head.get("lanes", []) if lane in out]
    write_register(head, lines)
    print(f"{done} lines have all they name; lanes still out: {', '.join(head['lanes']) or 'none'}")
    return 0


# ── the table people read ───────────────────────────────────────────────────────

BEGIN, END = "<!-- generated by Scripts/paperclip-register.py table -->", "<!-- end of what is generated -->"


def header_of(path):
    rows = []
    for row in text_of(path).split("\n")[:60]:
        if row.startswith("//"):
            rows.append(row.lstrip("/").strip())
        elif rows and row.strip() and not row.startswith("import"):
            break
        elif rows and not row.strip() and any("Changed" in r or "Copyright" in r for r in rows):
            break
    return " ".join(rows)


def table_text(lines):
    text = text_of(TABLE) or ""
    if BEGIN not in text or END not in text:
        return None
    by_path = collections.defaultdict(lambda: (set(), {}))
    for line in lines:
        for o in line["ours"]:
            by_path[o["path"]][0].add(line["id"])
    rows, mask = [], masker()
    for path in sorted(ported_files()):
        head = header_of(path)
        said = re.search(r"aperclip \(github\.com/paperclipai/paperclip\),?\s*(.*?)\s*(?:MIT, |Copyright)", head) or re.search(r"Paperclip's\s+(.*?)\s*\(MIT", head)
        source = re.sub(r"[ ,]*\bat dadbc495\b", "", said[1]).strip(" .,") if said else "see the file"
        changed = re.search(r"Changed:\s*(.*?)\.?\s*(?:See Ported/PAPERCLIP\.md|$)", head)
        ids = ", ".join(sorted(by_path[path][0])) if path in by_path else ""
        # A private word of theirs is its mark here too, as in the register.
        rows.append(mask(f"| `{path}` | {tidy(source)} | {tidy(changed[1]) if changed else ''} | {ids} |"))
    count = collections.Counter(line["how"] for line in lines)
    built = sum(1 for line in lines if line["state"] in BUILT)
    cases = collections.Counter(c["became"] for line in lines for _, c in cases_of(line))
    body = [BEGIN, "", "| LampBoard file | Paperclip source, at dadbc495 | what changed | behaviours |", "|---|---|---|---|", *rows, "",
            f"Behaviours followed, in `Ported/paperclip/register.jsonl`: {len(lines)}. "
            + ", ".join(f"{how} {n}" for how, n in sorted(count.items())) + f"; delivered or engine only {built}. "
            f"Of their cases: " + ", ".join(f"{b} {n}" for b, n in sorted(cases.items())) + ".", "", END]
    return text[:text.index(BEGIN)] + "\n".join(body) + text[text.index(END) + len(END):]


def tidy(text):
    return re.sub(r"\s+", " ", text).replace("|", "\\|").strip()


def table(_):
    _, lines = read_register()
    text = table_text(lines)
    if text is None:
        print(f"{TABLE} has lost its marks: {BEGIN}")
        return 1
    with open(TABLE, "w", encoding="utf-8") as handle:
        handle.write(text)
    return 0


def count(_):
    _, lines = read_register()
    cases = collections.Counter(c["became"] for line in lines for _, c in cases_of(line))
    built = [line for line in lines if line["state"] in BUILT]
    inside = collections.Counter(c["became"] for line in built for _, c in cases_of(line))
    exact = [line for line in built if not any(c["became"] == "unknown" for _, c in cases_of(line))]
    print(f"lines {len(lines)}; hooked {sum(1 for l in lines if l['theirs'])}; hooks {sum(len(l['theirs']) for l in lines)}")
    print(f"built {len(built)}, of which with no unknown case {len(exact)}")
    print("cases " + ", ".join(f"{k} {v}" for k, v in sorted(cases.items())))
    print("cases of the built rows " + ", ".join(f"{k} {v}" for k, v in sorted(inside.items())))
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    for name, call in (("check", check), ("arrived", arrived), ("table", table), ("count", count)):
        sub.add_parser(name).set_defaults(call=call)
    scanner = sub.add_parser("scan")
    scanner.add_argument("--row")
    scanner.set_defaults(call=scan)
    one = sub.add_parser("line", help="write one line by hand")
    one.add_argument("id")
    one.add_argument("--words")
    one.add_argument("--state", choices=sorted(STATES))
    one.add_argument("--how", choices=sorted(HOWS))
    one.add_argument("--why")
    one.add_argument("--ours", action="append", default=[], metavar="path#Symbol")
    one.add_argument("--theirs", action="append", default=[], metavar="path#declaration")
    one.add_argument("--case", action="append", default=[], metavar="'their title = same = path › our case'")
    one.add_argument("--new-case", action="append", default=[], metavar="'path › describe › title'")
    one.add_argument("--decision", action="append", default=[], metavar="D260")
    one.set_defaults(call=line_command)
    args = parser.parse_args()
    os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
    return args.call(args)


if __name__ == "__main__":
    sys.exit(main())
