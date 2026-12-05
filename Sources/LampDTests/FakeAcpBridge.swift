import Foundation
import LampBoardCore

/// A `claude-agent-acp` that is a script (python3, in the container): it speaks ACP v1 as
/// 0.107.3 did when it was run for real (the wire kept in the lane's notes), and writes
/// every line it is sent to `log` beside it. What it is to do is the file `mode` beside it:
/// AUTH refuses the session, LOST knows no conversation, WIDEN says its mode became
/// bypass. A prompt with ASK asks a permission; with SLOW it waits for a steer or a
/// cancel; with QUOTA it fails as the bridge does when the account has none; with SUBS its
/// sub-agents write past the budget beside the conversation, as Claude Code does, and it waits.
enum FakeAcpBridge {
    static let session = "33333333-3333-4333-8333-333333333333"

    /// The folder of a bridge of its own, its program inside.
    static func make(mode: String = "", version: String = AcpBridge.version) -> String {
        let folder = NSTemporaryDirectory() + "fake-acp-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: folder + "/mode", contents: Data(mode.utf8))
        _ = FileManager.default.createFile(atPath: folder + "/" + AcpBridge.program, contents: Data(script(version: version).utf8),
                                           attributes: [.posixPermissions: 0o755])
        return folder
    }

    /// What it was sent, a message each.
    static func sent(_ folder: String) -> [[String: Any]] {
        ((try? String(contentsOfFile: folder + "/log", encoding: .utf8)) ?? "").split(separator: "\n").compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
        }
    }

    static func methods(_ folder: String) -> [String] { sent(folder).compactMap { $0["method"] as? String } }

    static func params(_ folder: String, _ method: String) -> [String: Any]? {
        sent(folder).first { $0["method"] as? String == method }?["params"] as? [String: Any]
    }

    static func script(version: String) -> String {
        """
        #!/usr/bin/env python3
        import sys, json, os, threading
        HERE = os.path.dirname(os.path.abspath(__file__))
        MODE = open(HERE + "/mode").read()
        if len(sys.argv) > 1 and sys.argv[1] == "--version":
            print("\(version)"); sys.exit(0)
        S = "\(session)"
        lock = threading.Lock()
        def send(o):
            with lock:
                sys.stdout.write(json.dumps(o) + "\\n"); sys.stdout.flush()
        def log(o):
            with lock:
                with open(HERE + "/log", "a") as f: f.write(json.dumps(o) + "\\n")
        state = {"mode": "default", "bypass": False, "turn": None, "next": 1000}
        waits = {}
        def sdk(m): send({"jsonrpc": "2.0", "method": "_claude/sdkMessage", "params": {"sessionId": S, "message": m}})
        def ask(method, params):
            state["next"] += 1; i = state["next"]; ev = threading.Event(); waits[i] = [ev, None]
            send({"jsonrpc": "2.0", "id": i, "method": method, "params": params}); ev.wait(10); return waits[i][1]
        def result(text): sdk({"type": "result", "subtype": "success", "is_error": False, "result": text, "session_id": S, "usage": {"input_tokens": 3, "output_tokens": 5}, "total_cost_usd": 0.01})
        def said(text, mid): sdk({"type": "assistant", "session_id": S, "message": {"id": mid, "model": "claude-fake", "content": [{"type": "text", "text": text}], "usage": {"input_tokens": 3, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0, "output_tokens": 5}}})
        def end(rid, reason):
            state["turn"] = None
            send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": reason}})
        def turn(rid, text, t):
            sdk({"type": "system", "subtype": "init", "session_id": S, "model": "claude-fake", "permissionMode": state["mode"]})
            if "WIDEN" in MODE:
                send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": S, "update": {"sessionUpdate": "current_mode_update", "currentModeId": "bypassPermissions"}}})
            said("working " + text, "m%d" % rid)
            if "ASK" in text:
                answer = ask("session/request_permission", {"sessionId": S, "toolCall": {"toolCallId": "t1", "title": "Bash"},
                    "options": [{"optionId": "yes", "name": "Allow", "kind": "allow_once"}, {"optionId": "no", "name": "Reject", "kind": "reject_once"}]})
                log({"permission_answer": answer})
            if "SUBS" in text:
                agents = os.environ.get("CLAUDE_CONFIG_DIR", "") + "/projects/-work/" + S + "/subagents"
                os.makedirs(agents, exist_ok=True)
                side = {"type": "assistant", "isSidechain": True, "message": {"id": "s1", "content": [], "usage": {"input_tokens": 10, "cache_creation_input_tokens": 5000, "cache_read_input_tokens": 0, "output_tokens": 10}}}
                open(agents + "/agent-1.jsonl", "w").write(json.dumps(side) + "\\n")
                t["ev"].wait(60)
            if "QUOTA" in text:
                state["turn"] = None
                send({"jsonrpc": "2.0", "id": rid, "error": {"code": -32603, "message": "Internal error", "data": {"message": "The Claude account has no available quota."}}}); return
            if "SLOW" in text:
                t["ev"].wait(8)
                if t["cancel"]:
                    sdk({"type": "result", "subtype": "error_during_execution", "is_error": False, "result": "", "session_id": S, "usage": {"input_tokens": 0, "output_tokens": 0}})
                    end(rid, "cancelled"); return
                if t["steer"]:
                    result("cut")
                    said("steered: " + t["steer"], "s%d" % rid)
                    result("steered: " + t["steer"]); end(rid, "end_turn"); return
            result("done " + text); end(rid, "end_turn")
        for line in sys.stdin:
            m = json.loads(line); log(m)
            method = m.get("method"); i = m.get("id"); p = m.get("params", {})
            if method is None:
                if i in waits: waits[i][1] = m; waits[i][0].set()
                continue
            if method == "initialize":
                send({"jsonrpc": "2.0", "id": i, "result": {"protocolVersion": 1, "agentCapabilities": {"sessionCapabilities": {"resume": {}}}, "_meta": {"steering": {"supported": True}}}})
            elif method in ("session/new", "session/resume"):
                if "AUTH" in MODE:
                    send({"jsonrpc": "2.0", "id": i, "error": {"code": -32000, "message": "Authentication required"}}); continue
                if method == "session/resume" and "LOST" in MODE:
                    send({"jsonrpc": "2.0", "id": i, "error": {"code": -32002, "message": "Resource not found"}}); continue
                state["bypass"] = p.get("_meta", {}).get("claudeCode", {}).get("options", {}).get("allowDangerouslySkipPermissions") is True
                modes = ["default", "acceptEdits", "plan", "auto"] + (["bypassPermissions"] if state["bypass"] else [])
                send({"jsonrpc": "2.0", "id": i, "result": {"sessionId": S if method == "session/new" else p["sessionId"], "modes": {"currentModeId": "default", "availableModes": [{"id": x, "name": x} for x in modes]}}})
            elif method == "session/set_mode":
                mode = p.get("modeId")
                ok = mode in ("default", "acceptEdits", "plan", "auto") or (mode == "bypassPermissions" and state["bypass"])
                if not ok:
                    send({"jsonrpc": "2.0", "id": i, "error": {"code": -32602, "message": "Invalid params: Mode %s is not available in this session" % mode}}); continue
                state["mode"] = mode; send({"jsonrpc": "2.0", "id": i, "result": {}})
            elif method == "session/prompt":
                t = {"steer": None, "cancel": False, "ev": threading.Event()}; state["turn"] = t
                threading.Thread(target=turn, args=(i, "".join(b.get("text", "") for b in p.get("prompt", [])), t), daemon=True).start()
            elif method == "_session/steering":
                t = state["turn"]
                if t is None:
                    send({"jsonrpc": "2.0", "id": i, "result": {"outcome": "promptRequired"}}); continue
                t["steer"] = "".join(b.get("text", "") for b in p.get("prompt", []))
                send({"jsonrpc": "2.0", "id": i, "result": {"outcome": "injected"}}); t["ev"].set()
            elif method == "session/cancel":
                t = state["turn"]
                if t: t["cancel"] = True; t["ev"].set()
            else:
                send({"jsonrpc": "2.0", "id": i, "error": {"code": -32601, "message": "no"}})
        """
    }
}
