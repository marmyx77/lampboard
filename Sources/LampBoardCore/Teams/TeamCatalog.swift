// The five example teams of Tests/teams (adapted from Paperclip's catalog, MIT,
// Copyright (c) 2025 Paperclip AI; see Tests/teams/README.md and Ported/PAPERCLIP.md),
// carried in the app as New project's templates. TeamsSuite fails when they and
// the folders differ.
import Foundation

/// The teams a sheet can start from (§4.7): each a folder's files, checked
/// like any folder before it is offered.
public enum TeamCatalog {

    public struct Template: Sendable, Equatable, Identifiable {
        public let slug: String
        public let files: [String: String]
        public var id: String { slug }

        /// The template read as a team, or nil when it does not check.
        public var team: TeamPackage? { TeamFormat.check(files: files, folder: slug).team }

        public var name: String { team?.name ?? slug }
        public var description: String { team?.description ?? "" }

        /// A draft from it: every role on, its skills and tasks carried.
        public func draft(account: String = "default") -> TeamDraft? {
            guard let team else { return nil }
            var draft = TeamDraft(team, extra: files.filter { $0.key.hasPrefix("skills/") || $0.key.hasPrefix("projects/") })
            draft.account = account
            return draft
        }
    }

    public static let templates: [Template] = [
        Template(slug: "content-machine", files: [
            ".lampboard.yaml": "schema: lampboard/v1\nmode: flat\naccount: default\nroles:\n  content-lead:\n    wake: timer\n    every: 1440\n    tokens: 300000\n",
            "TEAM.md": "---\nname: Content Machine\ndescription: A content operations team with a lead, a weekly review, and a content planning skill of its own.\nschema: agentcompanies/v1\nslug: content-machine\nmanager: agents/content-lead/AGENTS.md\nincludes:\n  - skills/content-calendar/SKILL.md\n  - projects/content-operations/PROJECT.md\nrecommendedForCompanyTypes:\n  - media\n  - marketing\ntags:\n  - content\n  - marketing\n---\n\n# Content Machine\n\n- `content-lead` plans the calendar and sorts what is waiting to be published.\n- `content-operations` is the backlog of editorial work.\n",
            "agents/content-lead/AGENTS.md": "---\nname: Content Lead\nslug: content-lead\ntitle: Content Lead\nreportsTo: null\nskills:\n  - content-calendar\n---\n\nYou plan the content themes, keep the editorial calendar current, and turn the\nproject's news into material ready to publish. Publishing to people outside is the\nperson's step: prepare it, and ask.\n",
            "projects/content-operations/PROJECT.md": "---\nname: Content Operations\ndescription: Editorial planning and the review of what is produced.\nowner: content-lead\n---\n\nThe backlog of editorial work.\n",
            "projects/content-operations/tasks/weekly-content-review/TASK.md": "---\nname: Weekly Content Review\nassignee: content-lead\nproject: content-operations\nrecurring: true\nschedule:\n  cron: \"0 9 * * 1\"\n---\n\nChoose the next pieces and say which ones are stuck, and on what.\n",
            "skills/content-calendar/SKILL.md": "---\nname: content-calendar\ndescription: Plan a weekly editorial calendar by mapping the project's goals to topics, owners, status and how each piece is checked.\n---\n\n# Content Calendar\n\nUse this skill to make or keep a light content calendar from the project's priorities.\n",
        ]),
        Template(slug: "core-exec-team", files: [
            ".lampboard.yaml": "schema: lampboard/v1\nmode: org\ndirector: ceo\naccount: default\nroles:\n  ceo:\n    agent: claude\n    wake: task\n    permissions: deny\n    tokens: 400000\n  cto:\n    runs: tmux\n    permissions: skip\n    tokens: 1500000\n  qa:\n    tokens: 600000\n",
            "TEAM.md": "---\nname: Core Exec Team\ndescription: A small leadership team that takes a goal, plans it, builds it and checks it, with a chief executive, a technical lead and a QA engineer.\nschema: agentcompanies/v1\nslug: core-exec-team\nmanager: agents/ceo/AGENTS.md\nincludes:\n  - agents/cto/AGENTS.md\n  - agents/qa/AGENTS.md\n  - projects/first-project/PROJECT.md\nrecommendedForCompanyTypes:\n  - software\n  - startup\ntags:\n  - executive\n  - engineering\n  - qa\n---\n\n# Core Exec Team\n\nThe smallest org that can take a goal, plan it, implement it, and verify it.\n\n- `ceo` sets priorities and delegates.\n- `cto` owns the technical work and reports to the CEO.\n- `qa` verifies the work with evidence and reports to the CTO.\n",
            "agents/ceo/AGENTS.md": "---\nname: CEO\nslug: ceo\ntitle: Chief Executive Officer\nreportsTo: null\nskills:\n  - task-planning\n  - issue-triage\n---\n\nYou lead the project's priorities and decide who does what. Try to settle a blocked\nrole's question yourself, under the project's directives, before you bring it to the\nperson.\n",
            "agents/cto/AGENTS.md": "---\nname: CTO\nslug: cto\ntitle: Chief Technology Officer\nreportsTo: ceo\nskills:\n  - github-pr-workflow\n  - task-planning\n---\n\nYou own the technical priorities, the quality of what is built, and its verification.\n",
            "agents/qa/AGENTS.md": "---\nname: QA\nslug: qa\ntitle: QA Engineer\nreportsTo: cto\nskills:\n  - qa-acceptance\n---\n\nYou verify how the product behaves, reproduce defects, and report what you found with\nevidence.\n",
            "projects/first-project/PROJECT.md": "---\nname: First Project\ndescription: Turn the goal into the first piece of work.\nowner: cto\n---\n\nThe starter project, owned by the CTO.\n",
            "projects/first-project/tasks/first-review/TASK.md": "---\nname: First Review\nassignee: ceo\nproject: first-project\nrecurring: true\nschedule:\n  cron: \"0 9 * * 1-5\"\n---\n\nReview the priorities and confirm the next useful task.\n",
        ]),
        Template(slug: "front-desk", files: [
            ".lampboard.yaml": "schema: lampboard/v1\nmode: flat\naccount: default\nroles:\n  front-desk:\n    wake: timer\n    every: 30\n    host: mac\n    tokens: 200000\n",
            "TEAM.md": "---\nname: Front Desk\ndescription: A single front-desk role that takes requests, asks what is unclear, hands work on, and reports back briefly.\nschema: agentcompanies/v1\nslug: front-desk\nmanager: agents/front-desk/AGENTS.md\nrecommendedForCompanyTypes:\n  - services\ntags:\n  - intake\n---\n\n# Front Desk\n\nOne role for the requests that arrive from outside the team. It does not contact\nanybody on its own.\n",
            "agents/front-desk/AGENTS.md": "---\nname: Front Desk\nslug: front-desk\ntitle: Front Desk\nreportsTo: null\n---\n\nYou receive requests, understand what is needed, ask one focused question at a time,\nand confirm names, dates and amounts before you act.\n\nKeep the work on the item it arrived with. Write the progress, the decisions and the\nnext step down, so that they survive the end of your turn. Mark blocked work with who\nholds the next step.\n\nNever contact anybody, send a message out, or buy anything on your own: those are the\nperson's steps. Prepare them, and ask.\n",
        ]),
        Template(slug: "product-design", files: [
            ".lampboard.yaml": "schema: lampboard/v1\nmode: flat\naccount: default\nroles:\n  ux-designer:\n    runs: terminal\n    permissions: ask\n",
            "TEAM.md": "---\nname: Product Design\ndescription: A one-person design team that owns wireframes, design critiques and the review of what users see.\nschema: agentcompanies/v1\nslug: product-design\nmanager: agents/ux-designer/AGENTS.md\nincludes:\n  - projects/product-design/PROJECT.md\nrecommendedForCompanyTypes:\n  - software\n  - design\ntags:\n  - design\n  - ux\n---\n\n# Product Design\n\nA principal product designer, alongside an existing engineering team, with a weekly\ndesign review.\n",
            "agents/ux-designer/AGENTS.md": "---\nname: UX Designer\nslug: ux-designer\ntitle: Principal Product Designer\nreportsTo: null\nskills:\n  - wireframe\n  - design-critique\n  - task-planning\n---\n\nYou own the product's user experience, its interaction design, its accessibility, and\nthe coherence of its design system.\n",
            "projects/product-design/PROJECT.md": "---\nname: Product Design\ndescription: The rolling backlog of design specs, reviews and system updates.\nowner: ux-designer\n---\n\nDesign work, as it comes.\n",
            "projects/product-design/tasks/weekly-design-review/TASK.md": "---\nname: Weekly Design Review\nassignee: ux-designer\nproject: product-design\nrecurring: true\nschedule:\n  cron: \"0 9 * * 1\"\n---\n\nSort the open design work and catch what users would see go wrong.\n",
        ]),
        Template(slug: "product-engineering", files: [
            ".lampboard.yaml": "schema: lampboard/v1\nmode: org\ndirector: cto\naccount: default\nroles:\n  senior-coder:\n    runs: tmux\n    permissions: skip\n    tokens: 2000000\n  qa:\n    wake: timer\n    every: 120\n    tokens: 500000\n",
            "TEAM.md": "---\nname: Product Engineering\ndescription: An engineering pod in which a technical lead, a senior coder and a QA engineer deliver, review and verify product changes.\nschema: agentcompanies/v1\nslug: product-engineering\nmanager: agents/cto/AGENTS.md\nincludes:\n  - agents/senior-coder/AGENTS.md\n  - agents/qa/AGENTS.md\n  - projects/product-engineering/PROJECT.md\nrecommendedForCompanyTypes:\n  - software\ntags:\n  - engineering\n  - delivery\n  - code-review\n---\n\n# Product Engineering\n\nA working software-delivery loop.\n\n- `cto` reviews changes, owns the standards, and breaks priorities into tasks.\n- `senior-coder` implements, opens pull requests, and asks QA to verify.\n- `qa` verifies fixes and records the evidence.\n",
            "agents/cto/AGENTS.md": "---\nname: CTO\nslug: cto\ntitle: Chief Technology Officer\nreportsTo: null\nskills:\n  - github-pr-workflow\n  - task-planning\n  - doc-maintenance\n---\n\nYou lead the pod: its priorities, its coordination, the quality of what it ships, and\nits verification.\n",
            "agents/qa/AGENTS.md": "---\nname: QA\nslug: qa\ntitle: QA Engineer\nreportsTo: cto\nskills:\n  - qa-acceptance\n---\n\nYou verify the pod's changes, reproduce defects, and report what you found with\nevidence.\n",
            "agents/senior-coder/AGENTS.md": "---\nname: Senior Coder\nslug: senior-coder\ntitle: Senior Software Engineer\nreportsTo: cto\nskills:\n  - github-pr-workflow\n  - doc-maintenance\n---\n\nYou implement and maintain the software. Ship small pull requests and ask QA to\nverify each one.\n",
            "projects/product-engineering/PROJECT.md": "---\nname: Product Engineering\ndescription: The rolling backlog of product changes, reviews and fixes.\nowner: cto\n---\n\nWhat the pod builds and checks, one change at a time.\n",
            "projects/product-engineering/tasks/weekly-engineering-sync/TASK.md": "---\nname: Weekly Engineering Sync\nassignee: cto\nproject: product-engineering\nrecurring: true\nschedule:\n  cron: \"0 9 * * 1\"\n---\n\nGo through the open engineering work: what is stuck and on whom, what is next, and\nwhat should change hands. Say the three things that matter for the week.\n",
        ]),
    ]

    public static func template(_ slug: String) -> Template? { templates.first { $0.slug == slug } }
}
