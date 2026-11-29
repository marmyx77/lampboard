import LampBoardCore
import Foundation
import TestKit

/// The net over the transcripts (§6.2, P6 in the domain): the directives'
/// blocks become items as the agent meant them; a question at the end of a
/// long answer becomes an item held for its agent; nothing else is guessed.
enum TurnCaptureSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static func turn(_ text: String, id: String = "msg_1") -> TurnCapture.Turn {
        TurnCapture.Turn(session: "s1", project: "marketing", account: "work", messageId: id, text: text, at: t0)
    }

    static func created(_ events: [RegistroEvent]) -> [RegistroItem] {
        events.compactMap { if case .created(let item) = $0.change { return item }; return nil }
    }

    static let suite = TestSuite("TurnCapture", [

        TestCase("The directives' question block is an item with its proposal and deadline, not held back") { t in
            let text = """
            Ho controllato le campagne di ieri: Acme ha speso il 119% del budget.

            DOMANDA PER ALEX: alzo il budget di Acme a 35 € al giorno?
            PROPOSTA: lo lascio a 26 € e tolgo «fad» dalle parole chiave
            SCADENZA: 2027-01-16 18:00
            SE NON RISPONDE: resta in attesa
            """
            let items = created(TurnCapture.events(from: turn(text)))
            t.expectEqual(items.count, 1)
            t.expectEqual(items.first?.kind, .question)
            t.expectEqual(items.first?.title, "alzo il budget di Acme a 35 € al giorno?")
            t.expectEqual(items.first?.recommended?.label, "lo lascio a 26 € e tolgo «fad» dalle parole chiave")
            t.expectNotNil(items.first?.deadline, "the deadline read")
            t.expectEqual(items.first?.source.via, "block")
        },

        TestCase("The question block is addressed to anyone named in capitals, not to one name; prose and lowercase are not a block") { t in
            for label in ["QUESTION FOR YOU", "QUESTION FOR THE PERSON", "QUESTION FOR SAM", "DOMANDA PER ALEX"] {
                let items = created(TurnCapture.events(from: turn("\(label): ship the release?")))
                t.expectEqual(items.first?.title, "ship the release?", label)
            }
            for line in ["Question for you: ship the release?", "QUESTION FOR you: ship it?", "QUESTION FOR: ship it?",
                         "QUESTION FOR A B C D: ship it?", "QUESTION FOR SAM2: ship it?"] {
                t.expect(created(TurnCapture.events(from: turn(line))).allSatisfy { $0.source.via != "block" }, line)
            }
        },

        TestCase("A problem block is a problem; RECOVERED is a passing probe of it, never a close on the agent's word") { t in
            let problem = created(TurnCapture.events(from: turn("PROBLEMA: il feed dei dati live non risponde\nCOME SI VERIFICA: il prossimo giro di orario.sh")))
            t.expectEqual(problem.first?.kind, .problem)
            let key = problem.first?.identityKey ?? ""
            let back = TurnCapture.events(from: turn("Tutto a posto.\nRIENTRATO: il feed dei dati live, 10:30", id: "msg_2"),
                                          open: [(key, "il feed dei dati live non risponde")])
            t.expectEqual(back.map(\.change), [.probe(identityKey: key, ok: true)])
            let unknown = TurnCapture.events(from: turn("RIENTRATO: la stampante", id: "msg_3"), open: [(key, "il feed dei dati live non risponde")])
            t.expect(unknown.isEmpty, "a recovery of something not open is nothing")
        },

        TestCase("A question at the end of a long answer, addressed to the person, is held for its agent") { t in
            let text = String(repeating: "Ho fatto molte cose. ", count: 40) + "\n\nHo preparato due versioni del post. Vuoi che pubblichi stasera la prima?"
            let items = created(TurnCapture.events(from: turn(text)))
            t.expectEqual(items.first?.source.via, "net")
            t.expectEqual(items.first?.title, "Vuoi che pubblichi stasera la prima?")
            t.expectEqual(items.first?.options, [])
        },

        TestCase("Not a question to the person: rhetorical, in the middle, or not addressed — nothing") { t in
            for text in ["Come mai succede? Il token era scaduto. Rinnovato, funziona.",
                         "Che cosa manca?\n\nNiente: ho finito e il build passa.",
                         "Il test passa. Chi l'avrebbe detto?"] {
                t.expect(TurnCapture.events(from: turn(text)).isEmpty, text)
            }
        },

        TestCase("The same turn read twice is one write; the same question in two turns is one item with a counter") { t in
            let ask = "DOMANDA PER ALEX: rinnovo il dominio?\nPROPOSTA: sì, per un anno\nSCADENZA: 2027-01-20 12:00"
            let once = TurnCapture.events(from: turn(ask))
            let twice = TurnCapture.events(from: turn(ask))
            let other = TurnCapture.events(from: turn(ask, id: "msg_9"))
            let state = RegistroState(events: once + twice + other)
            t.expectEqual(state.all.count, 1)
            t.expectEqual(state.all.first?.count, 2)
        },

        TestCase("A turn the person wrote after: its questions were seen, not asked again; its problem still stands") { t in
            var replied = turn("PROBLEMA: il backup notturno non parte\n\nVuoi che lo rilanci?")
            replied.replied = true
            let items = created(TurnCapture.events(from: replied))
            t.expectEqual(items.map(\.kind), [.problem])
        },

        TestCase("Two conversations' «Procedo?» are two questions") { t in
            var a = turn("Ho tutto pronto. Procedo?", id: "m1")
            var b = turn("Ho tutto pronto. Procedo?", id: "m2")
            a.session = "s1"
            b.session = "s2"
            let state = RegistroState(events: TurnCapture.events(from: a) + TurnCapture.events(from: b))
            t.expectEqual(state.all.count, 2)
        },

        TestCase("Review 28/11: a label in prose is not a block; a turn that asked properly is not caught again") { t in
            t.expect(created(TurnCapture.events(from: turn("Problema: il build non passa, lo sistemo io."))).isEmpty, "prose")
            var asked = turn("Ho chiesto con lampd. Procedo?")
            asked.askedProperly = true
            t.expect(TurnCapture.events(from: asked).isEmpty, "asked properly")
        },

        TestCase("Real Inbox 28/11: a caught title is plain words, never Markdown") { t in
            let text = "Done.\n\n**Today, the window's edges, the usage box:** do you want them as they are or as in the [mock](https://example.com/m)?"
            t.expectEqual(created(TurnCapture.events(from: turn(text))).map(\.title),
                          ["Today, the window's edges, the usage box: do you want them as they are or as in the mock?"])
            t.expectEqual(created(TurnCapture.events(from: turn("QUESTION FOR YOU: merge `release/2` **today**?"))).first?.title, "merge release/2 today?")
            // Plain where the words are: a product, a glob, a name with underscores stay.
            for same in ["Keep 2 * 3 boxes?", "Delete *.log and *.tmp?", "Call __init__ twice?", "snake_case_name stays"] {
                t.expectEqual(PlainText.line(same), same)
            }
            t.expectEqual(PlainText.line("## **Ship** it, _the second one_?"), "Ship it, the second one?")
            t.expectEqual(PlainText.line("Two **versions. Which one?"), "Two versions. Which one?")
            // What an older lampd kept is plain in the Inbox too.
            let kept = RegistroSuite.inbox([RegistroSuite.ev(0, .created({ var i = RegistroSuite.item("q", .question); i.title = "**Today:** keep it?"; return i }()))], now: 1)
            t.expectEqual(kept.rows.first?.title, "Today: keep it?")
        },

        TestCase("Real Inbox 28/11: every numbered question at the end of a turn is caught, not only the last") { t in
            let text = """
            The page is done. Three choices are left:

            1. **The title:** do you want it as it is or shorter?
            2. The border's colour: grey or amber?
               (the mock has amber) which one?

            3. Should I publish tonight?
            """
            let events = TurnCapture.events(from: turn(text))
            let items = created(events)
            t.expectEqual(items.map(\.title), ["The title: do you want it as it is or shorter?",
                                               "The border's colour: grey or amber? (the mock has amber) which one?", "Should I publish tonight?"])
            t.expectEqual(RegistroState(events: events + TurnCapture.events(from: turn(text))).all.count, 3, "three items, once each")
            t.expectEqual(Set(items.map(\.source.via)), ["net"])
            t.expectEqual(created(TurnCapture.events(from: turn("Which way?\n\n- Should I merge it now?\n- Or wait for Monday?"))).count, 2)
            // A list nobody is asked by, and one question in a list of statements: as before.
            t.expect(created(TurnCapture.events(from: turn("Why?\n1. Was the token old?\n2. Was the network down?"))).isEmpty, "not addressed")
            t.expectEqual(created(TurnCapture.events(from: turn("Done:\n1. The build passes.\n2. Should I install it?"))).map(\.title), ["Should I install it?"])
        },

        TestCase("Real Inbox 28/11: a worktree's session belongs to its repository") { t in
            t.expectEqual(ProjectName.of("/home/dev/work/shop/.claude/worktrees/w-inbox"), "shop")
            t.expectEqual(ProjectName.of("/home/dev/work/shop/.claude/worktrees/w-inbox/Sources/App"), "shop")
            t.expectEqual(ProjectName.of("/home/dev/work/shop"), "shop")
            t.expectEqual(ProjectName.of("/home/dev/work/shop/"), "shop")
        },

        TestCase("English blocks too") { t in
            let items = created(TurnCapture.events(from: turn("QUESTION FOR YOU: merge the release branch?\nPROPOSAL: merge after the gate\nDEADLINE: 2027-01-16 09:00")))
            t.expectEqual(items.first?.title, "merge the release branch?")
        },
    ])
}
