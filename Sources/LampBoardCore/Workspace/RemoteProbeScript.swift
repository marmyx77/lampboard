import Foundation

/// The script that runs **on** the remote machine.
///
/// It lives in Core, and in one piece, for the same reason the hook script does:
/// it is a promise made to another machine, and a promise you cannot read in one
/// place is a promise nobody checks. It is also under test — the shape it emits is
/// what `RemoteSessionsDecoder` parses, and the two must not drift apart.
///
/// **Why the work happens there and not here.** Two of the three facts a row needs
/// are only true where the processes are: whether the pid is alive, and when the
/// transcript last changed. Shipping the files here and deciding locally would
/// answer both questions about the wrong machine.
///
/// Nothing is installed on the node and nothing is left behind: the script is
/// piped to `python3` over the ssh connection and dies with it.
public enum RemoteProbeScript {

    /// `python3` because it is the one interpreter present on every machine that
    /// runs Claude Code, and because the encoding rule below has to match
    /// `TranscriptLocator` exactly — expressing it in shell would mean two
    /// dialects of the same rule.
    public static let script = """
    import json, os, glob, re, sys
    from urllib.parse import unquote

    def encoded(cwd):
        return "-" + re.sub(r"[^a-zA-Z0-9]", "-", cwd.lstrip("/"))

    def alive(pid, proc_start):
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return False
        except PermissionError:
            # The process exists and belongs to somebody else: alive, if it is
            # still the session's. A reboot handed a dead session's pid to
            # root's tailscaled, and its row stayed, twice over (21/10/2026):
            # the start time below is asked all the same.
            pass
        except Exception:
            return False
        # A pid outlives its process: after a reboot, or once the counter wraps,
        # the same number names something else, and kill(pid, 0) says "alive"
        # about a session that is long gone. The session file remembers the
        # process's start time in clock ticks; on Linux /proc has the truth.
        if proc_start:
            try:
                with open("/proc/%d/stat" % pid) as stat:
                    after_comm = stat.read().rsplit(")", 1)[1].split()
                if after_comm[19] != str(proc_start):
                    return False
            except Exception:
                pass
        return True

    # Where each session sits in tmux, if it does (D132): the panes of the
    # default server, and each session's ancestors up to a pane's shell. Asked
    # once per probe; a machine without tmux, or with no server, has no places.
    panes = {}
    try:
        import subprocess, shutil
        # A non-interactive ssh keeps PATH short: Homebrew's tmux on a Mac is
        # looked for where it lives.
        tmux = shutil.which("tmux") or next((p for p in ("/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux")
                                             if os.access(p, os.X_OK)), None)
        listing = subprocess.run(
            [tmux, "-u", "list-panes", "-a", "-F", "#{pane_pid}\t#{session_name}\t#{window_index}\t#{pane_index}\t#{@lampboard}"],
            capture_output=True, text=True, timeout=3).stdout if tmux else ""
        for line in listing.splitlines():
            fields = line.split("\t")
            if len(fields) in (4, 5) and fields[0].isdigit():
                panes[int(fields[0])] = {"session": fields[1], "window": int(fields[2]), "pane": int(fields[3]),
                                         "launch": fields[4] if len(fields) == 5 else ""}
    except Exception:
        panes = {}

    # Without /proc (a Mac), one snapshot of the whole table rather than a ps
    # per step of every walk.
    parents = {}
    if panes and not os.path.isdir("/proc/self"):
        try:
            import subprocess
            for line in subprocess.run(["ps", "-A", "-o", "pid=,ppid="], capture_output=True, text=True,
                                       timeout=3).stdout.splitlines():
                fields = line.split()
                if len(fields) == 2 and fields[0].isdigit() and fields[1].isdigit():
                    parents[int(fields[0])] = int(fields[1])
        except Exception:
            parents = {}

    def parent(pid):
        if pid in parents:
            return parents[pid]
        try:
            with open("/proc/%d/stat" % pid) as stat:
                return int(stat.read().rsplit(")", 1)[1].split()[1])
        except Exception:
            return 0

    def tmux_place(pid):
        seen = 0
        while pid > 1 and seen < 16:
            if pid in panes:
                return panes[pid]
            pid = parent(pid)
            seen += 1
        return None

    # Where the person moved a session (D184): `SessionMoves`, one file per
    # session holding the folder. Its `cwd` is left alone, the transcript is
    # filed under it.
    def moved_to(sid):
        if not re.match(r"^[A-Za-z0-9_-]{1,128}$", sid):
            return None
        try:
            with open(os.path.expanduser("~/.lampboard/moves/") + sid) as handle:
                line = handle.readline().strip()
        except Exception:
            return None
        return line if line.startswith("/") else None

    # A session running from a folder thrown in the Trash (items 93-94): it belongs to the folder the
    # copy's `.trashinfo` names, below it as it ran; its `cwd` is left alone, for its transcript.
    def trashed_from(cwd):
        data = os.environ.get("XDG_DATA_HOME") or ""
        trashes = [os.path.expanduser("~/.local/share/Trash")]
        if data.startswith("/") and data + "/Trash" not in trashes:
            trashes.append(data + "/Trash")
        for trash in trashes:
            files = trash + "/files/"
            if not cwd.startswith(files):
                continue
            name, _, below = cwd[len(files):].partition("/")
            try:
                with open(trash + "/info/" + name + ".trashinfo") as handle:
                    for line in handle:
                        if line.startswith("Path="):
                            original = unquote(line[5:].strip())
                            if original.startswith("/"):
                                return original + ("/" + below if below else "")
            except Exception:
                pass
        return None

    # Where the process runs now: a folder thrown in the Trash while it ran (entry 112) is still named by its
    # file as it was at start, and only the process's own cwd has followed the folder into the Trash.
    def running_in(pid):
        try:
            return os.readlink("/proc/" + str(pid) + "/cwd")
        except Exception:
            return ""

    out = []
    for path in glob.glob(os.path.expanduser("~/.claude/sessions/*.json")):
        try:
            record = json.load(open(path))
            pid = int(os.path.basename(path).split(".")[0])
        except Exception:
            continue
        if not alive(pid, record.get("procStart")):
            continue
        cwd = record.get("cwd") or ""
        sid = str(record.get("sessionId") or "")
        # The session's own transcript, where `TranscriptLocator` derives it, or
        # wherever a session in a git worktree filed it under its session id.
        # Never the folder's other files: a project's folder holds every
        # conversation ever had there, and one of them speaking made all of its
        # sessions read as active (measured on the phone's first build: rows
        # quiet for a day and a half said "13m").
        own = os.path.expanduser("~/.claude/projects/") + encoded(cwd) + "/" + sid + ".jsonl"
        if sid and not os.path.isfile(own):
            found = glob.glob(os.path.expanduser("~/.claude/projects/*/") + glob.escape(sid) + ".jsonl")
            own = found[0] if found else own
        # Only the fallback, as on the Mac's own reading (`LiveSessionReader`):
        # when the conversation last spoke is in its tail, sent below, and the
        # decoder reads it there with `TranscriptActivity`, one rule for both
        # machines. Neither file date is that: tooling around a session rewrites
        # both while nothing is said.
        try:
            activity = os.path.getmtime(path)
        except OSError:
            continue
        try:
            activity = max(activity, os.path.getmtime(own))
        except OSError:
            pass
        # A miniature of the transcript's tail, in the same shape as the real
        # thing, so that the Mac reads a remote session with exactly the code it
        # reads a local one with. The rule for what these records mean, which
        # is a reply, what a compaction does to it, when a number is only a
        # floor, stays in one place: on the machine we actually update. This
        # side only projects the fields that rule reads, and judges nothing.
        tail = ""
        try:
            # `TranscriptActivity.tailLimit`: as much as the Mac reads of its own.
            size = os.path.getsize(own)
            with open(own, "rb") as handle:
                handle.seek(max(0, size - 65536))
                chunk = handle.read().decode("utf-8", "ignore")
            kept, replies = [], 0
            for line in reversed(chunk.split("\\n")):
                try:
                    entry = json.loads(line)
                except Exception:
                    continue
                if not isinstance(entry, dict):
                    continue
                message = entry.get("message") or {}
                usage = message.get("usage") or {}
                small = {"type": entry.get("type"), "timestamp": entry.get("timestamp")}
                if entry.get("compactMetadata") is not None:
                    small["compactMetadata"] = {}
                # Whether the turn ended (`TranscriptActivity.turnIsOpen`).
                if entry.get("type") == "system" and entry.get("subtype"):
                    small["subtype"] = entry.get("subtype")
                # A compaction's summary is not a prompt (D177).
                if entry.get("isCompactSummary"):
                    small["isCompactSummary"] = True
                if message.get("model"):
                    small["message"] = {"model": message.get("model"), "stop_reason": message.get("stop_reason"),
                                        "usage": {
                        k: usage.get(k, 0) for k in (
                            "input_tokens", "cache_creation_input_tokens",
                            "cache_read_input_tokens")}}
                    if usage.get("iterations"):
                        small["message"]["usage"]["iterations"] = usage["iterations"][-1:]
                    if message.get("model") != "<synthetic>" and usage:
                        replies += 1
                kept.append(small)
                # Two candidates rather than one: the first may report zeros at
                # the top level with the real figure inside `iterations`, and the
                # far end must not have to know that to send enough.
                if replies >= 2:
                    break
            tail = "\\n".join(json.dumps(x) for x in reversed(kept))
        except Exception:
            tail = ""
        out.append({
            "pid": pid,
            # The start the file names, checked above against the process: what
            # a Move from another machine needs to end that process and no other
            # (D166, W3). Without it the Mac's Move from elsewhere found nothing.
            "procStart": record.get("procStart"),
            "sessionId": record.get("sessionId"),
            "cwd": cwd,
            "movedTo": moved_to(sid),
            "trashedFrom": trashed_from(cwd) or trashed_from(running_in(pid)),
            "entrypoint": record.get("entrypoint"),
            "name": record.get("name"),
            "kind": record.get("kind"),
            "status": record.get("status"),
            # Since when Claude Code has said so: how long an `idle` has held (D177).
            "statusUpdatedAt": record.get("statusUpdatedAt"),
            "activityEpoch": int(activity),
            "contextTail": tail,
            # Only a terminal's session: an editor started from a pane hosts
            # its sessions under that pane too, and keeps its jump (D132).
            "tmux": tmux_place(pid) if panes and record.get("entrypoint") in (None, "cli")
                    and record.get("kind") != "bg" else None,
        })

    # The editor windows open on this machine, from the same lock files the Mac
    # reads for its own: the Remote-SSH extension runs here and writes them here.
    # Judged alive here too, because the pid means nothing anywhere else.
    windows = []
    for path in glob.glob(os.path.expanduser("~/.claude/ide/*.lock")):
        try:
            lock = json.load(open(path))
            folders = [f for f in (lock.get("workspaceFolders") or []) if isinstance(f, str) and f.startswith("/")]
            pid = int(lock.get("pid") or 0)
            mtime = int(os.path.getmtime(path))
        except Exception:
            continue
        if not folders:
            continue
        windows.append({
            "workspaceFolders": folders,
            "ideName": lock.get("ideName") or "",
            "pid": pid,
            "alive": bool(pid) and alive(pid, None),
            "mtimeEpoch": mtime,
        })

    # The sessions of another agent LampBoard started (r5.3 §21), by the tags
    # its start gave their tmux session, and for opencode its own last messages,
    # in the few fields `OpencodeState` reads.
    def opencode_messages(folder, created):
        base = os.environ.get("XDG_DATA_HOME") or ""
        base = base if base.startswith("/") else os.path.expanduser("~/.local/share")
        db = os.path.join(base, "opencode", "opencode.db")
        if not os.path.isfile(db):
            return None
        try:
            import sqlite3
            con = sqlite3.connect("file:" + db + "?mode=ro", uri=True, timeout=1)
            try:
                rows = con.execute("\(opencodeQuery)", (folder, int((created - 5) * 1000))).fetchall()
            finally:
                con.close()
        except Exception:
            return None
        small = []
        for kind, data in rows:
            try:
                body = json.loads(data)
            except Exception:
                continue
            if not isinstance(body, dict):
                continue
            when = body.get("time") if isinstance(body.get("time"), dict) else {}
            tools = [(part.get("state") or {}).get("status") for part in (body.get("content") or [])
                     if isinstance(part, dict) and part.get("type") == "tool" and isinstance(part.get("state"), dict)]
            small.append({"type": kind, "data": {
                "time": {k: when[k] for k in ("created", "completed") if isinstance(when.get(k), (int, float))},
                "finish": body.get("finish") if isinstance(body.get("finish"), str) else None,
                "error": bool(body.get("error")),
                "outcome": body.get("outcome") if isinstance(body.get("outcome"), str) else None,
                "tools": [t for t in tools if isinstance(t, str)]}})
        return small

    agents = []
    try:
        listing = subprocess.run([tmux, "-u", "list-panes", "-a", "-F", "\(agentFormat)"],
                                 capture_output=True, text=True, timeout=3).stdout if tmux else ""
        for line in listing.splitlines():
            fields = line.split("\t", 7)
            if len(fields) != 8 or not fields[0] or not fields[1] or not fields[4].isdigit() or not fields[5].isdigit():
                continue
            try:
                created = float(fields[3])
            except ValueError:
                created = 0
            record = {"agent": fields[0], "sessionId": fields[1], "folder": fields[7], "created": created,
                      "tmux": {"session": fields[6], "window": int(fields[4]), "pane": int(fields[5]), "launch": fields[2]}}
            if fields[0] == "opencode":
                record["opencode"] = opencode_messages(fields[7], created)
            agents.append(record)
    except Exception:
        agents = []

    json.dump({"sessions": out, "windows": windows, "agents": agents}, sys.stdout)
    """

    /// `OpencodeState.query` on one line, for a Python string.
    static var opencodeQuery: String { OpencodeState.query.replacingOccurrences(of: "\n", with: " ") }
    /// `AgentPane.format` written for a Python string: its tabs as `\t`.
    static var agentFormat: String { AgentPane.format.replacingOccurrences(of: "\t", with: "\\t") }
}
