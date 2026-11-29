#!/usr/bin/env python3
"""The Inbox tests' own line to the fake node (lampd-node.sh control).

A test on the simulator asks, one line each way; this runs it in the fake node's
container, never on this machine:

    <token> file <name>        three items of the project `docs`, named <name>-q, -t, -p,
                               and one of `api`, <name>-s
    <token> anew <name>        <name>-q asked again, with other options
    <token> answer <name> <o>  answered from the Mac
    <token> say <name> <text>  its agent writes back, and it is the person's turn
    <token> resolve <name>     its agent settles it
    <token> show <name>-<x>    the item, as `lampd item show` says it
    <token> box                what the conversation's box took, one line of JSON each
    <token> pause | go         the whole node stops, as a machine out of reach

USAGE  inbox-control.py <address> <port> <container> <file with the token>
"""
import json, re, secrets, socketserver, subprocess, sys

ADDRESS, PORT, CONTAINER, KEPT = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
if ADDRESS in ("", "0.0.0.0") or not re.fullmatch(r"lampboard-lampd-[a-z0-9-]+", CONTAINER):
    sys.exit("inbox-control: only a fake node's, on an address of this machine")
TOKEN = secrets.token_hex(16)
BOX = "b2000000-0000-4000-8000-000000000001"
PANE = "a1000000-0000-4000-8000-000000000001"
NAME = re.compile(r"[a-z0-9-]{1,40}$")
with open(KEPT, "w") as handle:
    handle.write(f"{ADDRESS}:{PORT}:{TOKEN}\n")


def node(*words):
    done = subprocess.run(["docker", "exec", "-u", "dev", "-e", "HOME=/home/dev", "-w", "/home/dev", CONTAINER, *words],
                          capture_output=True, text=True, timeout=60)
    return (done.stdout + done.stderr).strip()


def lampd(*words):
    return node("/home/dev/.local/bin/lampd", *words)


def item(*words):
    return lampd("item", "new", "--project", "docs", "--session", BOX, *words)


def question(name, options, again=False):
    words = ["--kind", "question", "--title", "Ship the docs today?", "--id", f"{name}-q" + ("2" if again else ""), "--identity", name,
             "--detail", "The build is green.", "--if-nothing", "They go out on Monday.", "--estimate", "2"]
    for value, label in options:
        words += ["--option", f"{value}={label}"]
    return item(*words)


def ask(line):
    words = line.split(" ")
    verb, rest = words[0], words[1:]
    if verb == "pause":
        return subprocess.run(["docker", "pause", CONTAINER], capture_output=True, text=True).stderr or "paused"
    if verb == "go":
        return subprocess.run(["docker", "unpause", CONTAINER], capture_output=True, text=True).stderr or "going"
    if verb == "box":
        return node("python3", "/opt/fixture/fixture.py", "box-log")
    if not rest or not NAME.fullmatch(rest[0]):
        return "not a name"
    name = rest[0]
    if verb == "file":
        return " ".join([
            question(name, [("ship", "Ship it"), ("wait", "Wait for Monday")]),
            item("--kind", "only_you", "--title", "Rotate the docs key", "--id", f"{name}-t", "--why", "It is your login.", "--check", "test -f /home/dev/rotated",
                 "--closes-when", "the new key answers", "--if-nothing", "The old key stays.",
                 "--do", json.dumps({"text": "Make a key", "command": "openssl rand -hex 32"}), "--do", json.dumps({"text": "Save it"})),
            item("--kind", "only_you", "--title", "Send a screenshot of the docs", "--id", f"{name}-p", "--why", "Only you see it.",
                 "--if-nothing", "The page stays as it is.", "--ask-file", "The front page"),
            # Its conversation runs in tmux: a phone can open its terminal.
            lampd("item", "new", "--project", "api", "--session", PANE, "--kind", "question", "--title", "Keep the retry policy?", "--id", f"{name}-s",
                  "--option", "keep=Keep it", "--option", "drop=Drop it", "--if-nothing", "It stays.")])
    if verb == "anew":
        return question(name, [("ship", "Ship it tonight"), ("never", "Never")], again=True)
    if verb == "answer" and len(rest) == 2 and NAME.fullmatch(rest[1]):
        return lampd("item", "answer", "--item", f"{name}-q", "--option", rest[1], "--device", "mac")
    if verb == "say":
        return lampd("item", "say", "--item", f"{name}-q", "--text", " ".join(rest[1:])[:200], "--by", "docs", "--back")
    if verb == "resolve":
        return lampd("item", "resolve", "--item", f"{name}-q", "--by", "docs", "--result", "Shipped.")
    if verb == "show":
        return lampd("item", "show", "--item", name)
    return "not a verb"


class Line(socketserver.StreamRequestHandler):
    timeout = 90

    def handle(self):
        said = self.rfile.readline(2000).decode("utf-8", "replace").strip()
        token, _, line = said.partition(" ")
        answer = ask(line) if secrets.compare_digest(token, TOKEN) else "no"
        self.wfile.write(answer.encode("utf-8"))


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


print(f"export LAMPBOARD_INBOX_CONTROL='{ADDRESS}:{PORT}:{TOKEN}'", flush=True)
Server((ADDRESS, PORT), Line).serve_forever()
