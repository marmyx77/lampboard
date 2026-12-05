import Foundation
import LampBoardCore

/// What each verb of `lampd` takes, checked before any verb runs: `--help`, `-h`,
/// an option or a word it does not know, an option with no value or given twice
/// print that verb's usage and do nothing. `lampd stop --help` turned the global
/// STOP on (28 November 2026): the arguments were never read, only looked for.
///
/// A verb that is not in the table is not a verb: adding one to the switch in
/// `LampD/main.swift` without a row here leaves it refused, never unchecked.
public enum LampDArguments {

    public enum Verdict: Equatable, Sendable {
        case run
        /// What to say on standard error, and the exit code.
        case refused(String, code: Int32)
    }

    struct Verb {
        /// `["team", "wake"]`: the words before the options.
        let path: [String]
        /// Options followed by a value, and those that may be given more than once.
        var values: Set<String> = []
        var repeated: Set<String> = []
        var flags: Set<String> = []
        /// How many words of its own it takes, and, when they are fixed, which.
        var words: ClosedRange<Int> = 0...0
        var known: Set<String>? = nil
        /// Takes `-- <folder>`.
        var folder = false
        /// Takes every word after `--` as it is: another program's (the ACP engine's Claude Code).
        var rest = false
        /// Its options carry a person's words: `-h` may be one of them.
        var freeText = false
        /// 2 asks Claude Code to block a call, so the hook's verb never ends with it.
        var refusal: Int32 = 2
        let usage: String
    }

    private static let itemBy: Set<String> = ["item", "by", "device"]

    static let verbs: [Verb] = [
        Verb(path: ["serve"], usage: "serve"),
        Verb(path: ["v1-stdio"], values: ["device", "role"], usage: "v1-stdio --device <id> [--role read|action]"),
        Verb(path: ["devices", "add"], values: ["name", "read", "action", "id", "from", "command"],
             usage: "devices add --name <name> --read <key> --action <key> [--id <id>] [--from <network,…>] [--command <path>]"),
        Verb(path: ["devices", "list"], usage: "devices list"),
        Verb(path: ["devices", "revoke"], words: 1...1, usage: "devices revoke <id>"),
        Verb(path: ["status"], usage: "status"),
        Verb(path: ["doctor"], usage: "doctor"),
        Verb(path: ["usage"], flags: ["cached"], usage: "usage [--cached]"),
        Verb(path: ["name"], words: 0...16, usage: "name [<name>]"),
        Verb(path: ["look"], usage: "look"),
        Verb(path: ["compare"], usage: "compare"),
        Verb(path: ["replay"], values: ["workspace"], words: 1...1, usage: "replay <flow.jsonl> [--workspace <folder>]"),
        Verb(path: ["mac-link"], usage: "mac-link"),
        Verb(path: ["routes"], usage: "routes"),
        Verb(path: ["rows"], usage: "rows"),
        Verb(path: ["release"], usage: "release"),
        Verb(path: ["places", "list"], usage: "places list   (where an agent's files may come from besides its project's folder)"),
        Verb(path: ["places", "add"], folder: true, usage: "places add -- <folder>   (the person's alone)"),
        Verb(path: ["places", "remove"], folder: true, usage: "places remove -- <folder>   (the person's alone)"),
        Verb(path: ["places", "off"], usage: "places off   (an agent's file may come from any folder but the home folder and the hidden ones; the person's alone)"),
        Verb(path: ["places", "on"], usage: "places on   (the project's folder and the places only, again)"),
        Verb(path: ["answers", "list"], usage: "answers list   (who may answer a project's requests at the most)"),
        Verb(path: ["answers", "cap"], values: ["project"], words: 1...1, known: ["anyone", "not_creator", "human_only", "none"],
             usage: "answers cap --project <p|*> anyone|not_creator|human_only|none   (the person's alone)"),
        Verb(path: ["projects", "list"], usage: "projects list"),
        Verb(path: ["folders"], values: ["in"], usage: FoldersCommand.usage),
        Verb(path: ["projects", "attach"], folder: true, usage: "projects attach -- <folder>"),
        Verb(path: ["projects", "detach"], folder: true, usage: "projects detach -- <folder>"),
        Verb(path: ["move"], values: ["session"], flags: ["back"], folder: true,
             usage: "move [--session <id>] -- <folder> | move [--session <id>] --back"),
        Verb(path: ["item", "new"],
             values: ["kind", "project", "title", "role", "session", "account", "author", "detail", "identity", "idempotency", "deadline",
                      "option", "recommended", "only-you-option", "act", "seq", "via", "every", "waiting", "proposal", "id", "text",
                      "provider-message", "why", "step", "check", "link", "link-title", "if-nothing", "do", "ask-file", "estimate",
                      "not-between", "option-detail", "suggest", "closes-when", "prior", "cause", "with", "rule", "request", "bundle", "acts"],
             repeated: ["with", "link", "link-title", "option", "only-you-option", "do", "ask-file", "option-detail"], flags: ["gesture", "verified"], freeText: true,
             usage: "item new --kind <k> --project <p> --title <t> [--role r] [--session id] [--account a] [--author a] [--detail d] "
                 + "[--identity k] [--idempotency k] [--deadline <date>|+<n>m] [--option id=label]… [--recommended id] [--only-you-option id]… "
                 + "[--act <json>] [--seq n] [--via v] [--every s] [--waiting reason] [--proposal <json>] [--id id] [--text t] "
                 + "[--provider-message m] [--gesture] [--verified] [--why w] [--step <command>] [--check <command>] "
                 + "[--link <https…>]… [--link-title t]… [--if-nothing w] [--do <step json>]… [--ask-file name]… [--estimate minutes] "
                 + "[--not-between \"HH:mm-HH:mm what it is\"] [--option-detail id=words]… [--suggest project/role] [--closes-when w] [--prior item] [--cause item] [--with item[=\"to Vercel\"]]… [--rule <kind of work>] [--request <json>|-] [--acts you|agent]\n"
                 + ItemFormat.examples),
        Verb(path: ["item", "probe"], values: ["project", "identity"], flags: ["ok", "fail", "error", "confirmed"],
             usage: "item probe --project p --identity k --ok|--fail [--confirmed]|--error"),
        Verb(path: ["item", "answer"], values: ["item", "option", "text", "seq", "device", "file", "version"], repeated: ["file"], freeText: true,
             usage: "item answer --item id [--option o] [--text t] [--seq n] [--file id]… [--version n] --device d"),
        Verb(path: ["item", "seen"], values: itemBy, usage: "item seen --item id [--device d]"),
        Verb(path: ["item", "resolve"], values: ["item", "by", "device", "result"], freeText: true,
             usage: "item resolve --item id [--result <what came of it>] [--by who]   (only after the person's words on it)"),
        Verb(path: ["item", "say"], values: ["item", "text", "by", "device", "file"], repeated: ["file"], flags: ["back"], freeText: true,
             usage: "item say --item id --text t [--back]   (an agent's reply; --back: it is the person's turn again)"),
        Verb(path: ["item", "tick"], values: ["item", "step", "device"], flags: ["off"], usage: "item tick --item id --step n [--off]"),
        Verb(path: ["item", "wake"], values: ["item", "device"], usage: "item wake --item id"),
        Verb(path: ["item", "reopen"], values: ["item", "device", "why"], usage: "item reopen --item id   (a watchdog's run: [--why words], work of the tree it watches)"),
        Verb(path: ["item", "archive"], values: ["item", "device"], usage: "item archive --item id --device d   (the person puts it away until it changes)"),
        Verb(path: ["item", "restore"], values: ["item", "device"], usage: "item restore --item id   (what was put away, back)"),
        // An agent's tidying of the person's cards, and the person's word on it (D420).
        Verb(path: ["item", "tidy", "policy"], values: ["mode", "allow"], repeated: ["allow"],
             usage: "item tidy policy [--mode open|allowlist|disabled [--allow project/role]…]   (whether agents may put the person's cards away; setting it is the person's alone)"),
        Verb(path: ["item", "tidy", "archive"], values: ["item", "reason"], freeText: true,
             usage: "item tidy archive --item id --reason <why>   (an agent puts a card of the person's away, under their policy; it comes back when it changes)"),
        Verb(path: ["item", "tidy", "restore"], values: ["item"], usage: "item tidy restore --item id   (an agent brings back a card it put away)"),
        Verb(path: ["item", "tidy", "propose"], values: ["project", "cards"], freeText: true,
             usage: "item tidy propose --project p --cards '{\"cards\":[{\"item\":\"id\",\"reason\":\"why\"}]}'|-   (at most 50 cards; the person chooses which)"),
        Verb(path: ["item", "tidy", "candidates"], values: ["project", "stale-days"],
             usage: "item tidy candidates --project p [--stale-days 60]   (each open card in one bucket: A and B proposed ticked, C unticked, D kept)"),
        Verb(path: ["item", "keep"], values: ["item", "device"], usage: "item keep --item id   (never put away by itself)"),
        Verb(path: ["item", "unread"], values: ["item", "device"], usage: "item unread --item id   (its dot again)"),
        Verb(path: ["item", "decide-by"], values: ["item", "by", "as", "device"], usage: "item decide-by --item id --by today|this_week|whenever|yyyy-MM-dd [--as <who you are>]"),
        Verb(path: ["item", "change"], values: ["item", "device"], usage: "item change --item id   (takes the answer back)"),
        Verb(path: ["item", "settle"], values: ["item", "device"], usage: "item settle --item id   (done, on the person's word)"),
        Verb(path: ["item", "spoke"], values: ["item", "device"], usage: "item spoke --item id --device d   (the person's own app says they wrote in its conversation)"),
        Verb(path: ["item", "retry"], values: ["item", "to", "device"], usage: "item retry --item id [--to <project/role|project#session>]"),
        Verb(path: ["item", "join"], values: ["item", "to", "device"], usage: "item join --item id --to <the item it is the same as>"),
        Verb(path: ["item", "attach"], values: ["item", "name"], usage: "item attach --item id [--name n]   (a picture, PDF, ZIP/Office file or text on standard input; prints its id)"),
        Verb(path: ["item", "file"], values: ["item", "file"], usage: "item file --item id --file id   (the picture on standard output)"),
        Verb(path: ["item", "done"], values: ["search", "by", "project", "before", "limit", "view", "outcome", "agent", "source", "since"], freeText: true,
             usage: "item done [--search words] [--by all|you|others] [--project p] [--before cursor] [--limit n]\n"
                 + "           [--view done|waiting|expired|archived|blocked] [--outcome o] [--agent a] [--source s] [--since <date>]"),
        Verb(path: ["item", "prior"], values: ["project"], words: 1...40, usage: "item prior --project p <words>"),
        Verb(path: ["language"], words: 0...1, usage: "language [system|<tag>]   (the language agents write to the person in)"),
        Verb(path: ["item", "withdraw"], values: itemBy.union(["reason", "device", "text"]), freeText: true,
             usage: "item withdraw --item id [--by who] [--reason w]   (an agent takes its own back; --device, the person's: closed for everyone, its agent told [--text why])"),
        Verb(path: ["item", "snooze"], values: ["item", "until"], usage: "item snooze --item id --until <date>|+<n>m"),
        Verb(path: ["item", "give"], values: ["item", "to", "device", "text", "holder"], freeText: true,
             usage: "item give --item id --to <project/role|project#session> [--holder <who had it when you looked>] [--text t --device d]"),
        Verb(path: ["item", "did"], values: ["item", "device"], usage: "item did --item id [--device d]"),
        Verb(path: ["item", "step"], values: ["item", "device"], usage: "item step --item id [--device d]   (the person's: runs the step lampd wrote on its own card)"),
        Verb(path: ["item", "drop"], values: ["item", "device"], usage: "item drop --item id [--device d]   (the person's: drops the task of lampd's own card; nothing starts it again)"),
        Verb(path: ["item", "undo"], values: ["item", "device"], usage: "item undo --item id [--device d]"),
        Verb(path: ["item", "approve"], values: ["item", "device"], usage: "item approve --item id --device d   (the person's verdict on work in review, as `work verdict --approve`)"),
        Verb(path: ["item", "request-changes"], values: ["item", "device", "text"], freeText: true,
             usage: "item request-changes --item id --text <what to change> --device d   (as `work verdict --changes --note`)"),
        Verb(path: ["item", "send-back"], values: ["item", "device"], usage: "item send-back --item id --device d   (as `work verdict --back`)"),
        Verb(path: ["item", "run"], values: ["item", "device"], usage: "item run --item id [--device d]"),
        Verb(path: ["item", "split"], values: ["item", "device"], usage: "item split --item id [--device d]"),
        Verb(path: ["item", "close"], values: ["item", "reason", "by"], usage: "item close --item id --reason r [--by who]"),
        Verb(path: ["item", "message"], values: ["session"], usage: "item message --session id   (a write: says a message came into the conversation; it reads nothing)"),
        Verb(path: ["item", "relink"], values: ["from", "to"], usage: "item relink --from id --to id"),
        Verb(path: ["item", "gone"], values: ["owner"], usage: "item gone --owner <project/role|project#session>"),
        Verb(path: ["item", "note"], values: ["item", "text"], freeText: true, usage: "item note --item id --text t"),
        Verb(path: ["item", "watchdog"], values: ["item", "role", "instructions"], flags: ["clear"], freeText: true,
             usage: "item watchdog --item id --role <role> [--instructions <words>] | --item id --clear   (the person's: who is woken when the whole work stops)"),
        Verb(path: ["item", "bug"], values: ["from", "title", "detail", "evidence"], repeated: ["evidence"], freeText: true,
             usage: "item bug --from <item> --title <words> [--detail <words>] --evidence <link>…   (a watchdog's run: a product bug, filed apart)"),
        Verb(path: ["item", "monitor"], values: ["item", "at", "in", "note", "service", "max"], flags: ["clear"], usage: "item monitor --item id (--at <when> | --in <seconds>) [--note t] [--service s] [--max n] | --item id --clear"),
        Verb(path: ["item", "digest"], values: ["project", "since", "last"], usage: "item digest --project p [--since <date>] [--last <fingerprint>]"),
        Verb(path: ["item", "list"], values: ["project", "kind"], flags: ["open", "answerable"], usage: "item list [--project p] [--kind k] [--open] | --answerable   (the requests of every project this run may answer)"),
        Verb(path: ["item", "reply"], values: ["item", "response"], freeText: true,
             usage: "item reply --item id --response <json>|-   (an agent's answer to a request that lets agents answer it, from a run)"),
        Verb(path: ["item", "respond"], values: ["item", "response", "device", "version"], freeText: true,
             usage: "item respond --item id --response <json>|- [--device d]   (the person's answer to a request)"),
        Verb(path: ["item", "skip"], values: ["item", "reason", "device"], flags: ["cancel"], freeText: true,
             usage: "item skip --item id [--reason r] [--cancel] [--device d]   (no answer; --cancel: questions only)"),
        Verb(path: ["item", "dismiss"], values: ["item", "reason", "device"], freeText: true,
             usage: "item dismiss --item id [--reason r] [--device d]   (out of the way, and still answerable)"),
        Verb(path: ["item", "product", "add"],
             values: ["item", "type", "provider", "external", "title", "url", "summary", "status", "health", "file", "folder", "line", "column"],
             flags: ["primary"], freeText: true,
             usage: "item product add --item id --type preview_url|runtime_service|pull_request|branch|commit|artifact|document --title t [--url u] "
                 + "[--provider p] [--external id] [--summary s] [--status draft|active|ready_for_review] [--health unknown|healthy|unhealthy] [--primary] "
                 + "[--file <path in the folder> [--folder f] [--line n] [--column n]]"),
        Verb(path: ["item", "review"], values: ["product", "item", "revision", "quote", "text", "device"], freeText: true,
             usage: "item review --product id [--item id] [--revision n] | --product id --quote <passage> --text t   (a delivered text as it was read, and the person's words on it)"),
        Verb(path: ["item", "resubmit"], values: ["item", "request"], usage: "item resubmit --item id [--request <json>|-]   (what was sent back for changes, sent again)"),
        Verb(path: ["item", "deliver"], values: ["item", "file", "title", "summary"], repeated: ["file"], freeText: true,
             usage: "item deliver --item id --file <path> [--file <path> …] [--title t] [--summary s]   (a file of this folder, once for its bytes)"),
        Verb(path: ["item", "product", "update"], values: ["product", "title", "url", "summary", "health"],
             flags: ["primary", "not-primary", "no-url", "no-summary"], freeText: true,
             usage: "item product update --product id [--title t] [--url u|--no-url] [--summary s|--no-summary] [--health h] [--primary|--not-primary]"),
        Verb(path: ["item", "product", "move"], values: ["product", "to", "by"],
             usage: "item product move --product id --to active|ready_for_review|merged|closed|failed|archived|reopened"),
        Verb(path: ["item", "product", "remove"], values: ["product"], usage: "item product remove --product id   (taken off its item)"),
        Verb(path: ["item", "product", "list"], values: ["item"], flags: ["live"], usage: "item product list --item id [--live]   (live: each pull request and service as it is now)"),
        Verb(path: ["item", "require"], values: ["item", "deliverable"], repeated: ["deliverable"], flags: ["none"],
             usage: "item require --item id [--deliverable key=Label … | --none]   (the person's review a task needs, and where it stands)"),
        Verb(path: ["item", "product", "preview"], values: ["product"], usage: "item product preview --product id   (the first rows of a delivered CSV)"),
        Verb(path: ["item", "product", "star"], values: ["item", "product"], flags: ["off"], usage: "item product star --item id [--product id] [--off]   (the person's star on «Made», on one card with --product; --off takes it away)"),
        Verb(path: ["pattern"], usage: "pattern   (lampd's own: a form's patterns on standard input, in a process that can be stopped)"),
        Verb(path: ["item", "stats"], values: ["project", "role", "since"], flags: ["json", "rules"],
             usage: "item stats [--project p] [--role r] [--since <day>|<moment>|-<n>m|h|d] [--rules] [--json]   (counts, never a word of an item)"),
        Verb(path: ["item", "show"], values: ["item"], usage: "item show --item id"),
        Verb(path: ["item", "revision"], values: ["item", "sha"], usage: "item revision --item id [--sha <sha256>]   (the bytes a request was asked of)"),
        Verb(path: ["inbox"], flags: ["json", "counts"], usage: "inbox [--json] | inbox --counts [--json]   (the figures, no item's words)"),
        Verb(path: ["today"], flags: ["json"], usage: "today [--json]"),
        Verb(path: ["collect"], values: ["since"], usage: "collect [--since 6h]"),
        Verb(path: ["handoff"], values: ["session"], usage: "handoff --session <id>"),
        Verb(path: ["tokens"], values: ["session", "since"], usage: "tokens --session <id> [--since <date>]"),
        Verb(path: ["rotation"], values: ["session", "cwd", "instructions"], usage: "rotation --session <id> [--cwd dir] [--instructions fp]"),
        Verb(path: ["task", "run"], values: ["spec"], usage: "task run --spec <file.json>"),
        Verb(path: ["task", "start"], values: ["spec"], flags: ["auto"], usage: "task start --spec <file.json> [--auto]"),
        Verb(path: ["task", "resume"], values: ["id"], usage: "task resume --id <task>"),
        Verb(path: ["task", "stop"], values: ["id", "project", "role", "reason"], usage: "task stop --id <task> | --project p --role r  [--reason r]"),
        Verb(path: ["task", "exec"], values: ["id", "run"], usage: "task exec --id <task> --run <n>"),
        Verb(path: ["grant", "list"], usage: "grant list"),
        Verb(path: ["grant", "set"], values: ["project", "role", "permissions", "tools", "folders", "mcp", "confine"],
             usage: "grant set --project <p> --role <r> [--permissions edits|plan|auto|list|skip] [--tools <a,b>] [--folders <f,g>] [--mcp all|none|<a,b>] "
                 + "[--confine none|folder]   (the person's alone)"),
        Verb(path: ["grant", "revoke"], values: ["project", "role"], usage: "grant revoke --project <p> --role <r>   (the person's alone)"),
        Verb(path: ["task", "say"], values: ["id", "text"], flags: ["now"], usage: "task say --id <task> --text <words> [--now]   (the person's alone)"),
        Verb(path: ["task", "guard"], values: ["group", "mark", "grace"], usage: "task guard --group <n> --mark <word>"),
        Verb(path: ["task", "acp"], values: ["bridge", "node", "claude"], rest: true, usage: "task acp --bridge <path> [--node <path>] --claude <path> -- <claude's words>   (a run's, on the ACP engine)"),
        Verb(path: ["task", "cancel-turn"], values: ["id"], usage: "task cancel-turn --id <task>   (the person's alone: the turn it is in ends, the run goes on)"),
        Verb(path: ["task", "list"], usage: "task list"),
        Verb(path: ["task", "history"], values: ["before"], flags: ["json"], usage: "task history [--before <at>,<run>] [--json]"),
        Verb(path: ["skill"], values: ["reference"], words: 0...1, known: ["path", "hook"],
             usage: "skill [--reference tasks|teams|commands|examples] | skill path | skill hook"),
        Verb(path: ["task", "live"], values: ["id", "run"], flags: ["json"], usage: "task live [--id <task> [--run <n>]] [--json]"),
        Verb(path: ["task", "log"], values: ["id", "run", "try", "from", "before", "limit", "show", "find"], flags: ["follow", "json", "raw"], freeText: true,
             usage: "task log --id <task> [--run <n>] [--try <n>] [--from <place> | --before <place>] [--limit <n>] [--show all|tools|errors] "
                 + "[--find <words>] [--follow] [--json | --raw]"),
        Verb(path: ["task", "quiet"], values: ["id", "run", "wait", "device"], flags: ["fine"],
             usage: "task quiet --id <task> [--run <n>] --wait <minutes> | --fine   (the person's word on a run that writes nothing)"),
        Verb(path: ["task", "retry"], values: ["id", "run", "key", "allow", "role"],
             usage: "task retry --id <task> [--run <n>] [--key <k>] | --allow <project> [--role <role>]"),
        Verb(path: ["task", "cap"], values: ["scope", "max"], usage: "task cap --scope machine|project:<p>|role:<p>/<r>|account:<a> [--max <n>|none]"),
        Verb(path: ["costs", "accounts"], values: ["set", "billing", "plan", "price", "currency", "closed", "revision"], flags: ["json", "yearly"],
             usage: "costs accounts [--json] | --set a [--billing b] [--plan p] [--price n [--yearly]] [--currency USD] [--closed yes|no] [--revision n]"),
        Verb(path: ["budget", "list"], flags: ["json"], usage: "budget list [--json]"),
        Verb(path: ["budget", "set"], values: ["scope", "metric", "window", "zone", "amount", "warn", "hard", "notify", "unpriced", "reserve", "active"],
             usage: "budget set --scope role:p/r|project:p|account:a|machine [--metric tokens|owed|worth|percent] [--window 5h|7d|week|month|lifetime] "
                 + "[--zone z] [--amount n, 0 is off] [--warn percent] [--hard on|off] [--notify on|off] [--unpriced block|allow] [--reserve n] [--active on|off]"),
        Verb(path: ["budget", "raise"], values: ["incident", "amount", "note"], freeText: true, usage: "budget raise --incident id --amount n [--note words]"),
        Verb(path: ["budget", "keep"], values: ["incident", "note"], freeText: true, usage: "budget keep --incident id [--note words]"),
        Verb(path: ["budget", "close"], values: ["scope"], usage: "budget close --scope s   (a role or a project that is gone)"),
        Verb(path: ["budget", "log"], usage: "budget log"),
        Verb(path: ["round"], usage: "round"),
        Verb(path: ["costs"], values: ["by", "project", "role", "account", "run", "item", "from", "to", "period"], flags: ["json", "gaps", "count-again"],
             usage: "costs [--by role|role-model|project|model|account|provider|biller|kind|item] [--project p] [--role r] [--account a] [--run id] "
                 + "[--item id] [--from date] [--to date] [--period 5h|24h|7d|week|month|all] [--gaps] [--count-again] [--json]"),
        Verb(path: ["team", "check"], words: 1...1, usage: "team check <folder>"),
        Verb(path: ["team", "wake"], values: ["project", "trigger", "role"], usage: "team wake --project p [--trigger t] [--role r]"),
        Verb(path: ["team", "done"], values: ["project", "role"], flags: ["failed", "progress", "no-progress"],
             usage: "team done --project p [--role r] [--failed] [--progress|--no-progress]"),
        Verb(path: ["team", "log"], values: ["project", "role"], usage: "team log --project p [--role r]"),
        Verb(path: ["team", "apply"], values: ["folder", "files", "expect"], usage: "team apply --folder f [--files -] [--expect token]"),
        Verb(path: ["team", "roles"], values: ["project"], words: 0...1, known: ["on", "off"], usage: "team roles --project p [on|off]"),
        Verb(path: ["team", "live"], usage: "team live"),
        Verb(path: ["team", "files"], values: ["folder"], flags: ["token"], usage: "team files --folder f [--token]"),
        Verb(path: ["team", "history"], values: ["project", "role", "path", "before"], flags: ["json"],
             usage: "team history --project p [--role r] [--path f] [--before n] [--json]   (who changed the team's files, newest first)"),
        Verb(path: ["team", "diff"], values: ["project", "path", "from", "to"], usage: "team diff --project p --path f --to n [--from n]"),
        Verb(path: ["team", "restore"], values: ["project", "to", "path", "expect"], flags: ["yes"],
             usage: "team restore --project p --to n --yes [--path f] [--expect t]   (the files as change n left them; no cap and no permission of a role changes by it)"),
        Verb(path: ["team", "account"], values: ["name", "folder", "project", "use"], flags: ["forget", "json"],
             usage: "team account [--json | --name n --folder f | --name n --forget | --project p --use n]"),
        Verb(path: ["role", "test"], values: ["project", "role", "draft"], flags: ["no-hello", "json"],
             usage: "role test --project p [--role r] [--draft -] [--no-hello] [--json]   (starts the agent once and spends; --no-hello does not; "
                 + "--draft: settings that are not saved, on standard input, kept nowhere)"),
        Verb(path: ["role", "show"], values: ["project", "role"], flags: ["json"], usage: "role show --project p --role r [--json]"),
        Verb(path: ["role", "revise"], values: ["project", "role", "note"], freeText: true, usage: "role revise --project p --role r --note <what to change>   (its proposer is told, and proposes it again)"),
        Verb(path: ["role", "proposals"], values: ["project"], flags: ["all", "json"], usage: "role proposals --project p [--all] [--json]"),
        Verb(path: ["role", "duplicate"], values: ["project", "role"], usage: "role duplicate --project p --role r   (a draft with its words and settings)"),
        Verb(path: ["role", "purge"], values: ["project", "role"], flags: ["yes"], usage: "role purge --project p --role r --yes   (one that ended and spent nothing)"),
        Verb(path: ["role", "draft", "new"], values: ["project", "name", "id"], flags: ["json"], freeText: true, usage: "role draft new --project p --name <name> [--id x] [--json]"),
        Verb(path: ["role", "draft", "list"], values: ["project"], flags: ["json"], usage: "role draft list --project p [--json]"),
        Verb(path: ["role", "draft", "show"], values: ["id"], usage: "role draft show --id x"),
        Verb(path: ["role", "draft", "set"], values: ["id", "expect"], flags: ["json"], usage: "role draft set --id x [--expect revision] [--json]   (what changes, as JSON on standard input; null takes a field away)"),
        Verb(path: ["role", "draft", "test"], values: ["id"], flags: ["no-hello", "json"], usage: "role draft test --id x [--no-hello] [--json]"),
        Verb(path: ["role", "draft", "finish"], values: ["id"], usage: "role draft finish --id x   (written, tested, ready; the test spends)"),
        Verb(path: ["role", "draft", "drop"], values: ["id"], usage: "role draft drop --id x"),
        Verb(path: ["role", "list"], values: ["project"], flags: ["json"], usage: "role list --project p [--json]"),
        Verb(path: ["role", "pause"], values: ["project", "role"], usage: "role pause --project p --role r   (a run of it is stopped; what waits for it is kept)"),
        Verb(path: ["role", "resume"], values: ["project", "role"], flags: ["all"],
             usage: "role resume --project p --role r | --all   (your pause alone, of one role or of all of them: its budget, STOP and the project's stop stay)"),
        Verb(path: ["role", "terminate"], values: ["project", "role"], flags: ["yes"], usage: "role terminate --project p --role r --yes   (its runs stopped; its history kept; it does not come back)"),
        Verb(path: ["role", "retry"], values: ["project", "role"], usage: "role retry --project p --role r   (tries again what failed, now; the test spends)"),
        Verb(path: ["role", "model"], values: ["project", "role", "model"], flags: ["json"], usage: "role model --project p --role r [--model name|default] [--json]   (the person's; read by anybody)"),
        Verb(path: ["role", "program"], values: ["project", "role", "program"], flags: ["json"], usage: "role program --project p --role r [--program /abs/path|default] [--json]   (the person's wrapper of Claude Code its runs start; read by anybody)"),
        Verb(path: ["role", "clear"], values: ["project", "role"], usage: "role clear --project p --role r   (its error back to idle; nothing is started, its history stays)"),
        Verb(path: ["role", "approve"], values: ["project", "role"], usage: "role approve --project p --role r   (your yes to its proposal: written, tested, ready; the test spends)"),
        Verb(path: ["role", "reject"], values: ["project", "role"], usage: "role reject --project p --role r   (not now)"),
        Verb(path: ["role", "engine"], values: ["project", "role", "engine"], flags: ["json"],
             usage: "role engine --project p --role r [--engine acp|cli|default] [--json]   (how Claude Code runs: read by anybody, set by the person)"),
        Verb(path: ["role", "may"], values: ["project", "role", "propose", "allow", "deny", "reset", "assign"], repeated: ["allow", "deny", "reset"], flags: ["json"],
             usage: "role may --project p --role r [--propose on|off] [--allow s]… [--deny s]… [--reset s]… [--assign team|project|r,r] [--json]"),
        Verb(path: ["role", "template"], values: ["name", "as", "project"], freeText: true,
             usage: "role template [--name coder|qa|security|ux] [--as <name>] [--project p]   (with no name: the list)"),
        Verb(path: ["role", "chart"], values: ["project", "role"], flags: ["json"], usage: "role chart --project p [--role r] [--json]"),
        Verb(path: ["work", "show"], values: ["project", "item"], flags: ["json"], usage: "work show [--project p] [--item id] [--json]"),
        Verb(path: ["work", "take"], values: ["item", "expect"], usage: "work take --item id [--expect state,…]   (a role's run alone)"),
        Verb(path: ["work", "release"], values: ["item"], usage: "work release --item id   (the run that has it)"),
        Verb(path: ["work", "review"], values: ["item"], usage: "work review --item id   (the run that has it)"),
        Verb(path: ["work", "verdict"], values: ["item", "note"], flags: ["approve", "changes", "back"], freeText: true,
             usage: "work verdict --item id --approve | --changes --note n | --back   (the person's: work in review, and what it made)"),
        Verb(path: ["work", "review-policy"], values: ["item", "policy"],
             usage: "work review-policy --item id --policy anyone|not_creator|human_only   (who gives that verdict: yours; a run only makes it stricter)"),
        Verb(path: ["work", "block"], values: ["item", "on"], usage: "work block --item id [--on id,…]   (the run that has it)"),
        Verb(path: ["work", "assign"], values: ["item", "to", "priority"], flags: ["backlog"], usage: "work assign --item id --to role [--priority p] [--backlog]   (yours, or the team's director's)"),
        Verb(path: ["work", "depends"], values: ["item", "on"], usage: "work depends --item id [--on id,…]   (yours, or the team's director's)"),
        Verb(path: ["work", "part"], values: ["item", "of"], usage: "work part --item id [--of id]   (yours, or the team's director's)"),
        Verb(path: ["work", "messages"], values: ["project", "role"], flags: ["json"], usage: "work messages --project p --role r [--json]   (yours)"),
        Verb(path: ["work", "edit"], values: ["id", "text", "version"], freeText: true, usage: "work edit --id <message> --text t --version n   (yours)"),
        Verb(path: ["work", "discard"], values: ["id", "version"], usage: "work discard --id <message> [--version n]   (yours)"),
        Verb(path: ["work", "order"], values: ["project", "role", "ids"], usage: "work order --project p --role r --ids <message,…>   (yours)"),
        Verb(path: ["work", "now"], values: ["id"], usage: "work now --id <message>   (yours: what runs is stopped for it)"),
        Verb(path: ["work", "session"], values: ["project", "role", "item", "from-run", "max-runs", "max-input", "max-hours"], flags: ["fresh", "no-limits"],
             usage: "work session --project p --role r [--item id] --fresh | --from-run <run> | [--max-runs n] [--max-input n] [--max-hours n] [--no-limits]   (yours)"),
        Verb(path: ["work", "timer"], values: ["project", "role", "every", "daily-runs", "daily-cents"], flags: ["off", "only-with-work", "no-on-demand"],
             usage: "work timer --project p --role r --every <minutes> [--only-with-work] [--no-on-demand] [--daily-runs n] [--daily-cents n] | --off   (yours)"),
        Verb(path: ["role", "files"], values: ["project", "role"], flags: ["json"], usage: "role files --project p --role r [--json]"),
        Verb(path: ["role", "read"], values: ["project", "role", "path"], usage: "role read --project p --role r --path f   (the file on standard output)"),
        Verb(path: ["role", "write"], values: ["project", "role", "path", "expect"], usage: "role write --project p --role r --path f [--expect token|none]   (its text on standard input; the token is role files')"),
        Verb(path: ["role", "remove"], values: ["project", "role", "path", "expect"], flags: ["yes"], usage: "role remove --project p --role r --path f --expect token --yes"),
        Verb(path: ["folder", "set"], values: ["project", "folder", "task", "work", "together", "pull-request", "base", "branch", "branch-template", "in"], flags: ["machine", "off", "clear"],
             usage: "folder set --project p | --folder <path> | --task <id> | --machine  [--work shared|worktree] [--together auto|serialize|allow] "
                 + "[--pull-request yes|no] [--base <ref>] [--branch-template t] [--branch <one there is>] [--in <folder>] [--off | --clear]"),
        Verb(path: ["folder", "list"], flags: ["json"], usage: "folder list [--json]"),
        Verb(path: ["folder", "show"], values: ["id"], flags: ["json"], usage: "folder show --id <worktree or run> [--json]"),
        Verb(path: ["folder", "check"], values: ["id"], usage: "folder check --id <worktree>   (why it stays, or that it may go)"),
        Verb(path: ["folder", "remove"], values: ["id"], usage: "folder remove --id <worktree>   (git worktree remove; only one lampd made, with nothing in it git has not)"),
        Verb(path: ["goal", "show"], values: ["project", "item"], flags: ["json"], usage: "goal show --project p [--item id] [--json]"),
        Verb(path: ["ask"], usage: "ask   (a team page's ask from a phone: one JSON object on standard input, its answer as JSON; an agent's acts refused)"),
        Verb(path: ["goal", "set"], values: ["project", "item", "text", "measure", "target", "current", "by", "status", "owner", "parent", "expect"], freeText: true,
             usage: "goal set --project p [--text t] [--measure m] [--target n] [--current n] [--by yyyy-MM-dd] "
                 + "[--status planned|active|achieved|cancelled] [--owner r] [--parent <project whose goal it serves>] [--expect revision]   (an empty value clears one)\n"
                 + "goal set --project p --item id --text t   (a task's own goal; empty: it carries its project's again)"),
        Verb(path: ["guard"], refusal: 1, usage: "guard   (Claude Code's PreToolUse hook: the call on standard input)"),
        Verb(path: ["stop"], values: ["project"], usage: "stop [--project p]   (every agent, or one project's team; a turn already running is not interrupted)"),
        Verb(path: ["resume"], values: ["project"], usage: "resume [--project p]"),
        Verb(path: ["retries"], words: 0...1, known: ["on", "off", "status"], usage: "retries [on|off]   (lampd tries failed and lost work again by itself, within its brakes; the person's word)"),
        Verb(path: ["workspace", "show"], values: ["project"], flags: ["json"], usage: "workspace show --project p [--json]   (a project's setup and services: off, on or changed, what ran, what is red)"),
        Verb(path: ["workspace", "allow"], values: ["project"], usage: "workspace allow --project p   (yours alone: lets the setup .lampboard/workspace.json says now run around its roles' runs)"),
        Verb(path: ["workspace", "off"], values: ["project"], usage: "workspace off --project p   (yours alone)"),
        Verb(path: ["workspace", "log"], values: ["project", "run"], usage: "workspace log --project p [--run r]   (every command and service, and the faults)"),
        Verb(path: ["workspace", "sweep"], usage: "workspace sweep   (what a crashed run left: stopped, its ports given back, each said)"),
        Verb(path: ["away"], words: 1...1, known: ["on", "off"], usage: "away on|off"),
        Verb(path: ["agents"], flags: ["runs", "json"], usage: "agents [--runs [--json]]"),
        Verb(path: ["agents", "allow"], values: ["agent", "project", "role"],
             usage: "agents allow --project p --role r | --agent <type>   (yours alone: what runs a role, or a folder's agent, as it is now)"),
        Verb(path: ["agents", "disallow"], values: ["agent", "project", "role"], usage: "agents disallow --project p --role r | --agent <type>"),
        Verb(path: ["agents", "test"], values: ["spec"], flags: ["no-hello", "json"],
             usage: "agents test --spec <file.json> [--no-hello] [--json]   (starts the agent once and spends; --no-hello does not)"),
        Verb(path: ["version"], usage: "version"),
        Verb(path: ["--version"], usage: "--version"),
    ] + CatalogCommand.verbs + SkillCommand.verbs + TeamFolderCommand.verbs + RoutineCommand.verbs + InterviewCommand.verbs + AskFirstCommand.verbs

    /// The verb's row and its own arguments; `item --kind …` is `item new`, `voce` is `item`.
    static func find(_ arguments: [String]) -> (verb: Verb, rest: [String])? {
        guard let first = arguments.first else { return nil }
        var words = arguments
        if first == "voce" { words[0] = "item" }
        if words[0] == "item", words.count > 1, words[1].hasPrefix("--"), words[1] != "--help" { words.insert("new", at: 1) }
        return verbs.filter { words.starts(with: $0.path) }.max { $0.path.count < $1.path.count }
            .map { ($0, Array(words.dropFirst($0.path.count))) }
    }

    /// Whether the verb may run with these arguments. Looks at nothing else and
    /// touches nothing.
    public static func check(_ arguments: [String]) -> Verdict {
        guard let (verb, rest) = find(arguments) else {
            // `lampd team`, `lampd team --help`, `lampd item frobnicate`: the family's verbs.
            let family = arguments.first.map { $0 == "voce" ? "item" : $0 } ?? ""
            let lines = verbs.filter { $0.path.count > 1 && $0.path[0] == family }.map { "  lampd \($0.usage)" }
            if lines.isEmpty { return .refused("no such verb: \(arguments.first ?? "")", code: 2) }
            return .refused("usage:\n" + lines.joined(separator: "\n"), code: 2)
        }
        func refused(_ why: String?) -> Verdict {
            .refused((why.map { "\($0); nothing was done\n" } ?? "") + "usage: lampd \(verb.usage)", code: verb.refusal)
        }
        var seen: Set<String> = []
        var words: [String] = []
        var i = 0
        while i < rest.count {
            let word = rest[i]
            if word == "--help" || word == "-h" { return refused(nil) }
            if word == "--" {
                if verb.rest { break }
                guard verb.folder, rest.count - i == 2 else { return refused("-- takes one folder") }
                words.append(rest[i + 1])
                break
            }
            guard word.hasPrefix("-"), word != "-" else {
                words.append(word)
                i += 1
                continue
            }
            let name = word.hasPrefix("--") ? String(word.dropFirst(2)) : ""
            guard verb.values.contains(name) || verb.flags.contains(name) else { return refused("unknown option \(word)") }
            if !seen.insert(name).inserted, !verb.repeated.contains(name) { return refused("\(word) given twice") }
            if verb.flags.contains(name) {
                i += 1
                continue
            }
            guard i + 1 < rest.count else { return refused("\(word) needs a value") }
            let value = rest[i + 1]
            // As the item verbs read them: what starts with `--` is an option, never a value.
            if value == "--help" || (value == "-h" && !verb.freeText) { return refused(nil) }
            if value.hasPrefix("--") { return refused("\(word) needs a value") }
            i += 2
        }
        if verb.folder {
            // The one word is the folder after `--`; a word before it is not.
            guard words.count <= 1, rest.contains("--") == !words.isEmpty else { return refused("unknown argument \(words.first ?? "")") }
            return .run
        }
        guard verb.words.contains(words.count) else {
            return refused(words.count > verb.words.upperBound ? "unknown argument \(words[verb.words.upperBound])" : "an argument is missing")
        }
        if let known = verb.known, let odd = words.first(where: { !known.contains($0) }) { return refused("unknown argument \(odd)") }
        if verb.path == ["team", "apply"], let at = rest.firstIndex(of: "--files"), rest[at + 1] != "-" {
            return refused("--files takes only -, the standard input")
        }
        return .run
    }
}
