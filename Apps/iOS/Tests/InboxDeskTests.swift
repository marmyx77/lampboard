import XCTest
import LampBoardCore
@testable import LampBoardMobile

extension InboxDraftStore {
    /// A folder of the test's own.
    static func scratch() -> InboxDraftStore {
        InboxDraftStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("inbox-\(UUID().uuidString)"))
    }
}

/// A machine with a Registro, whose answers the test decides.
@MainActor
final class RegistroMachine: LightsSource {
    let id = "node-1"
    let displayName = "build.example.com"
    let kind = SourceKind.node
    var terminal: TerminalAvailability { .available }
    let registro: DemoRegistro
    private(set) var asked: [RegistroAction] = []
    private(set) var prepared = 0
    private(set) var pictures: [Data] = []
    /// What the machine does with the next thing asked of it.
    var onAct: (RegistroAction) throws -> Void = { _ in }
    var onPrepare: () throws -> Void = {}
    var onPicture: () throws -> Void = {}
    var answers = true
    var pages: [DonePage] = []
    private(set) var queries: [DoneQuery] = []

    init(now: @escaping @MainActor () -> Date) { registro = DemoRegistro(start: now(), now: now, how: ["quiet"]) }

    func hello() async throws -> SourceHello { SourceHello(protocolVersion: 1, minClient: 1, serverVersion: "test", stateAge: 0) }
    func snapshot() async throws -> LightsSnapshot { LightsSnapshot(seq: 0, sessions: [], stateAt: t0, reachable: true, unreachableSince: nil) }
    func events(since seq: UInt64) -> AsyncThrowingStream<LightsEvent, Error> { AsyncThrowingStream { _ in } }
    func transcript(_ sessionId: String, last: Int) async throws -> TranscriptSlice { TranscriptSlice(messages: [], omitted: 0) }
    func send(_ command: LightsCommand) async throws {}
    func makeTerminal(for sessionId: String) -> TerminalTransport? { nil }
    func inbox() async -> RegistroInboxJSON.Payload? { answers ? registro.payload : nil }
    var takesItemActions: Bool { true }
    func prepareToAct() async throws {
        prepared += 1
        try onPrepare()
    }
    func act(onItem action: RegistroAction) async throws {
        guard action.verb != .seen else { return }
        asked.append(action)
        try onAct(action)
        try registro.act(action)
    }
    func putPicture(_ data: Data, named name: String, item: String) async throws -> String {
        try onPicture()
        pictures.append(data)
        return registro.put(data)
    }
    func inboxPage(_ query: DoneQuery) async -> DonePage? {
        queries.append(query)
        return pages.isEmpty ? nil : pages.removeFirst()
    }
}

/// The six seconds and what comes after them (D203): nothing is sent twice, nothing
/// is lost, and what is not known is said.
@MainActor
final class InboxDeskTests: XCTestCase {

    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var source: RegistroMachine!
    private var desk: InboxDesk!
    private var store: InboxDraftStore!
    private var expired: (@MainActor () -> Void)?
    private var ended = 0
    private var offline: String?

    override func setUp() async throws {
        source = RegistroMachine(now: { self.clock })
        store = .scratch()
        desk = make()
        await load()
    }

    private func make() -> InboxDesk {
        var reach = InboxReach()
        reach.source = { [source] id in id == "node-1" ? source : nil }
        reach.now = { self.clock }
        reach.reload = { await self.load() }
        reach.offline = { _ in self.offline }
        reach.opens = { _, _ in true }
        reach.starts = { _ in true }
        reach.background = { expired in
            self.expired = expired
            return { self.ended += 1 }
        }
        return InboxDesk(store: store, reach: reach)
    }

    private func load() async {
        let askedAt = clock
        let found = await source.inbox().map { ["node-1": $0] } ?? [:]
        desk.arrived(found, of: ["node-1"], askedAt: askedAt)
    }

    private func row(_ name: String) throws -> RegistroInboxJSON.RowPayload { try XCTUnwrap(desk.rows.first { $0.id == "node-1/" + name }) }
    private func local(_ name: String) -> InboxLocal? { desk.drafts.local["node-1/" + name] }

    /// Lets what was started finish.
    private func settle(_ until: () -> Bool) async {
        for _ in 0..<400 where !until() { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    private func wait(_ seconds: TimeInterval) {
        clock = clock.addingTimeInterval(seconds)
        desk.beat()
    }

    private func held(_ name: String = "spend", _ words: String = "Cap it") throws {
        desk.write("node-1/" + name, words)
        desk.sendWords(try row(name))
        XCTAssertEqual(local(name)?.stage, .held)
    }

    // MARK: - The six seconds

    func testNothingLeavesBeforeItsTime() async throws {
        try held()
        XCTAssertEqual(desk.text("node-1/spend"), "", "the field is empty: the words are in the box")
        wait(5.9)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(source.asked.isEmpty)
        wait(0.2)
        await settle { !self.source.asked.isEmpty }
        XCTAssertEqual(source.asked, [RegistroAction(item: "spend", verb: .say, text: "Cap it")])
        await settle { self.local("spend") == nil }
        XCTAssertNil(local("spend"), "its machine shows it: it is the machine's")
        XCTAssertEqual(try row("spend").facts?.thread?.last?.message.text, "Cap it")
        XCTAssertEqual(source.prepared, 1, "the way there was looked at when it was pressed")
    }

    func testADemoThatStandsStillSendsOnlyWhenTold() async throws {
        desk.reach.leaves = { false }
        try held()
        wait(60)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(source.asked.isEmpty)
        XCTAssertEqual(local("spend")?.stage, .held)
        desk.leave("node-1/spend")
        await settle { !self.source.asked.isEmpty }
        XCTAssertEqual(source.asked.count, 1)
    }

    func testUndoSendsNothingAndGivesTheWordsBack() async throws {
        try held()
        desk.cancel("node-1/spend")
        wait(10)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(source.asked.isEmpty)
        XCTAssertEqual(desk.text("node-1/spend"), "Cap it")
        XCTAssertEqual(ended, 1, "no time is asked of iOS for what is not leaving")
    }

    func testSendNowSendsOnce() async throws {
        try held()
        desk.leave("node-1/spend")
        desk.leave("node-1/spend")
        wait(7)
        await settle { self.local("spend") == nil }
        XCTAssertEqual(source.asked.count, 1)
    }

    /// Two taps are one answer, and a second thing waits for the first.
    func testOneThingOfTheirsAtATime() async throws {
        try held()
        desk.say(try row("spend"), .option, "Accept 115 $", choice: "ok")
        XCTAssertEqual(local("spend")?.say.kind, .words)
        XCTAssertEqual(desk.said["node-1/spend"]?.bad, true)
    }

    // MARK: - A kill, the background

    /// The phone dies in the six seconds: nothing was sent, the words are in the field.
    func testAKillInTheSixSecondsLosesNothingAndSendsNothing() async throws {
        try held()
        desk.say(try row("prs"), .option, "Merge both", choice: "m")
        // A desk made again from what is on disk: the app, killed and opened.
        desk = make()
        await load()
        wait(30)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(source.asked.isEmpty)
        XCTAssertEqual(desk.text("node-1/spend"), "Cap it")
        XCTAssertNil(local("spend"))
        XCTAssertEqual(local("prs")?.stage, .kept, "a choice is kept, and one press sends it")
        desk.resend("node-1/prs")
        wait(6.1)
        await settle { !self.source.asked.isEmpty }
        XCTAssertEqual(source.asked.map(\.option), ["m"])
    }

    /// It dies while the answer leaves: it may have gone, and it is not sent again unseen.
    func testAKillWhileItLeavesIsLookedForBeforeItIsSentAgain() async throws {
        let wrote = expectation(description: "leaving")
        // The press below sends again: once is what is waited for here.
        wrote.assertForOverFulfill = false
        source.onAct = { _ in wrote.fulfill() }
        try held()
        wait(6.1)
        await fulfillment(of: [wrote], timeout: 5)
        // On disk as it was the moment before its machine answered.
        var drafts = InboxDrafts()
        drafts.local["node-1/spend"] = InboxLocal(InboxSay(.words, text: "Cap it", pressed: clock, to: "director"), .sent, known: [])
        store.save(drafts)
        desk = make()
        XCTAssertEqual(local("spend")?.maybe, true)
        await load()
        XCTAssertNil(local("spend"), "its machine shows it: it had arrived")
        XCTAssertEqual(source.asked.count, 1)
        // And where its machine does not show it, it is kept, and a press sends it.
        drafts.local = ["node-1/prs": InboxLocal(InboxSay(.words, text: "Merge them", pressed: clock, to: "blog"), .sent, known: [])]
        store.save(drafts)
        desk = make()
        await load()
        XCTAssertEqual(local("prs")?.stage, .kept)
        desk.resend("node-1/prs")
        await settle { self.local("prs")?.stage == .held }
        wait(6.1)
        await settle { self.source.asked.count == 2 }
        XCTAssertEqual(source.asked.last?.text, "Merge them")
    }

    /// The app leaves the screen in the six seconds: the time asked of iOS lets them
    /// pass and the words go; if iOS takes it back first, they stay, and it is said.
    func testTheBackgroundInTheSixSeconds() async throws {
        try held()
        XCTAssertNotNil(expired, "time was asked of iOS")
        wait(6.1)
        await settle { self.local("spend") == nil }
        XCTAssertEqual(source.asked.count, 1)
        wait(1)
        XCTAssertEqual(ended, 1, "and given back")
        try held("prs", "Merge them")
        expired?()
        XCTAssertEqual(local("prs")?.stage, .kept)
        XCTAssertEqual(desk.said["node-1/prs"]?.text, "LampBoard was closed before it left: nothing was sent.")
        wait(30)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(source.asked.count, 1, "what is kept never leaves by itself")
    }

    // MARK: - No link

    /// Airplane mode: the words are kept and said, and one press sends them after.
    func testOfflineTheWordsAreKeptAndSaid() async throws {
        offline = "build.example.com"
        XCTAssertEqual(desk.item(try row("spend")).goes.text, "build.example.com does not answer. What you write is kept here and not sent.")
        desk.write("node-1/spend", "Cap it")
        desk.sendWords(try row("spend"))
        XCTAssertEqual(local("spend")?.stage, .kept)
        wait(60)
        XCTAssertTrue(source.asked.isEmpty)
        XCTAssertEqual(desk.item(try row("spend")).thread.last?.state.hasSuffix("kept here, not sent"), true)
        XCTAssertEqual(desk.item(try row("spend")).thread.last?.buttons.map(\.id), ["discard"])
        offline = nil
        XCTAssertEqual(desk.item(try row("spend")).thread.last?.buttons.map(\.id), ["resend", "discard"])
        desk.resend("node-1/spend")
        wait(6.1)
        await settle { self.local("spend") == nil }
        XCTAssertEqual(source.asked.map(\.text), ["Cap it"])
    }

    /// The link is gone when it is pressed, and the screen did not know: kept, said.
    func testALinkThatWentBeforeItLeftKeepsTheWords() async throws {
        source.onPrepare = { throw ItemFailure(.notSent, "it did not answer in time") }
        try held()
        wait(6.1)
        await settle { self.local("spend")?.stage == .kept }
        XCTAssertNil(local("spend")?.maybe)
        XCTAssertEqual(desk.said["node-1/spend"]?.text, "Not sent: it did not answer in time.")
        XCTAssertTrue(source.asked.isEmpty)
    }

    /// The link goes while it leaves, and it had arrived: found, and never sent twice.
    func testAnAnswerCutOffThatArrivedIsNotSentAgain() async throws {
        source.onAct = { action in
            try self.source.registro.act(action)
            throw ItemFailure(.unknown, "the connection closed")
        }
        desk.say(try row("spend"), .option, "Cap at 60 $", choice: "cap")
        wait(6.1)
        await settle { self.source.asked.count == 1 && self.local("spend") == nil }
        XCTAssertNil(local("spend"))
        XCTAssertEqual(desk.said["node-1/spend"]?.text, "It had arrived.")
        XCTAssertEqual(source.asked.count, 1)
    }

    /// The link goes while it leaves, and it had not arrived: kept, said to be unsure,
    /// then, once its machine shows nothing, not sent.
    func testAnAnswerCutOffThatDidNotArriveIsKept() async throws {
        source.onAct = { _ in throw ItemFailure(.unknown, "the connection closed") }
        try held()
        wait(6.1)
        await settle { self.local("spend")?.stage == .kept }
        XCTAssertEqual(local("spend")?.maybe, true)
        XCTAssertEqual(desk.item(try row("spend")).thread.last?.state.hasSuffix("kept here: it may have arrived"), true)
        // A second thing does not cover one that may have gone.
        desk.say(try row("spend"), .option, "Cap at 60 $", choice: "cap")
        XCTAssertEqual(local("spend")?.say.kind, .words)
        clock = clock.addingTimeInterval(6)
        await load()
        XCTAssertNil(local("spend")?.maybe, "its machine shows none: it did not arrive")
        XCTAssertEqual(local("spend")?.stage, .kept)
    }

    func testARefusalGivesTheWordsBackWithItsReason() async throws {
        source.onAct = { _ in throw ItemFailure(.refused, "no such item: spend") }
        try held()
        wait(6.1)
        await settle { self.local("spend") == nil && self.desk.said["node-1/spend"] != nil }
        XCTAssertEqual(desk.text("node-1/spend"), "Cap it")
        XCTAssertEqual(desk.said["node-1/spend"]?.text, "Not sent: no such item: spend.")
        XCTAssertEqual(desk.notice, "«Hosting: cap at 60 $ or accept 115 $?»: Not sent: no such item: spend.", "said over the list when its page is not open")
    }

    // MARK: - The question changes, another device answers

    /// The question changes in the six seconds: it does not leave (D200).
    func testAQuestionThatChangesUnderTheHandsStopsTheAnswer() async throws {
        desk.say(try row("spend"), .option, "Cap at 60 $", choice: "cap")
        var item = try XCTUnwrap(source.registro.state["spend"]?.item)
        item.id = "spend-2"
        item.options = [ItemOption(id: "cap", label: "Cap at 80 $"), ItemOption(id: "ok", label: "Accept 130 $")]
        source.registro.write(.created(item))
        await load()
        XCTAssertNil(local("spend"))
        wait(6.1)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(source.asked.isEmpty)
        XCTAssertEqual(desk.said["node-1/spend"]?.text, "The question changed after you read it: nothing was sent. Your words are back in the field.")
        XCTAssertEqual(desk.text("node-1/spend"), "Cap at 60 $")
    }

    /// Two devices on one item: the Mac answers while this phone holds its own.
    func testAnotherDeviceAnswersFirst() async throws {
        desk.say(try row("spend"), .option, "Cap at 60 $", choice: "cap")
        source.registro.write(.answered(item: "spend", option: "ok", text: nil, seq: nil, device: "mac"))
        await load()
        XCTAssertNil(local("spend"))
        wait(6.1)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(source.asked.isEmpty)
        XCTAssertTrue(desk.said["node-1/spend"]?.text.hasPrefix("You answered it from another device meanwhile") == true)
    }

    /// The two arrive together: the machine keeps the first, and the second is not
    /// shown as if it had been taken.
    func testTwoAnswersAtOnceTheSecondIsSaidNotTaken() async throws {
        source.onAct = { _ in self.source.registro.write(.answered(item: "spend", option: "ok", text: nil, seq: nil, device: "mac")) }
        desk.say(try row("spend"), .option, "Cap at 60 $", choice: "cap")
        wait(6.1)
        await settle { self.desk.said["node-1/spend"] != nil }
        XCTAssertNil(local("spend"))
        XCTAssertEqual(desk.said["node-1/spend"]?.text, "It had been answered from another device already: yours was not taken. Your words are back in the field.")
        XCTAssertEqual(source.registro.state["spend"]?.answer, "ok")
    }

    /// A gift goes with its words, which are in the conversation, and with who had it
    /// when it was read, on a machine that keeps the first gift (A-A09: `archive` in
    /// its `can`); taken back, an answer that its machine has not shown yet is not
    /// shown as sent.
    func testAGiftKeepsItsWordsAndAnAnswerIsTakenBack() async throws {
        let read = try row("disk")
        XCTAssertTrue(desk.item(read).here.can.contains(InboxClose.word), "this machine keeps the first gift")
        desk.say(read, .give, "Please take this one.", choice: "node/keeper")
        wait(6.1)
        await settle { self.local("disk") == nil }
        XCTAssertEqual(source.asked.last, RegistroAction(item: "disk", verb: .give, text: "Please take this one.", to: "node/keeper",
                                                         holder: read.facts?.holder ?? ""))
        XCTAssertEqual(try row("disk").facts?.thread?.last?.message.what, "give")
        desk.say(try row("spend"), .option, "Cap at 60 $", choice: "cap")
        wait(6.1)
        await settle { self.local("spend") == nil }
        desk.press(ItemButton(.change, "Change my answer"), on: try row("spend"))
        await settle { self.source.asked.last?.verb == .change && (try? self.row("spend").view) == .todo }
        XCTAssertEqual(try row("spend").view, .todo)
    }

    // MARK: - Pictures

    private func png(_ side: Int) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
            .image { context in UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: side, height: side)) }.pngData()!
    }

    /// Two named pictures: chosen, sent together, up before the words that carry them.
    func testNamedPicturesGoTogether() async throws {
        XCTAssertEqual(desk.item(try row("gsc")).actions.first { $0.act == .pictures }?.enabled, false)
        desk.attach([png(20), png(30)], to: "node-1/gsc", slot: 0)
        let item = desk.item(try row("gsc"))
        XCTAssertEqual(item.slots.map { $0.file != nil }, [true, true])
        desk.press(try XCTUnwrap(item.actions.first { $0.act == .pictures }), on: try row("gsc"))
        wait(6.1)
        await settle { !self.source.asked.isEmpty }
        XCTAssertEqual(source.pictures.count, 2)
        XCTAssertEqual(source.asked.first?.files?.count, 2)
        XCTAssertEqual(source.asked.first?.verb, .answer)
    }

    func testPicturesThatDoNotArriveKeepTheWords() async throws {
        desk.attach([png(20)], to: "node-1/spend")
        source.onPicture = { throw ItemFailure(.refused, "this machine's disk is nearly full: under 5 GB would be left") }
        try held()
        wait(6.1)
        await settle { self.local("spend")?.stage == .kept }
        XCTAssertEqual(desk.said["node-1/spend"]?.text, "Its pictures did not arrive: this machine's disk is nearly full: under 5 GB would be left.")
        XCTAssertTrue(source.asked.isEmpty)
        XCTAssertEqual(local("spend")?.say.files.count, 1, "kept with the words")
    }

    /// A photo of a phone: HEIC is made a JPEG an agent can read, a big one smaller,
    /// and nothing of where it was taken goes with it.
    func testAPictureIsMadeReady() throws {
        XCTAssertEqual(try InboxPictures.ready(png(20)).get(), png(20), "a screenshot goes as it is")
        // Noise, which no format makes small.
        let noisy = UIGraphicsImageRenderer(size: CGSize(width: 2400, height: 2400), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { context in
            for x in stride(from: 0, to: 2400, by: 3) { for y in stride(from: 0, to: 2400, by: 3) {
                UIColor(red: .random(in: 0...1), green: .random(in: 0...1), blue: .random(in: 0...1), alpha: 1).setFill()
                context.fill(CGRect(x: x, y: y, width: 3, height: 3))
            } }
        }
        let big = try XCTUnwrap(noisy.pngData())
        XCTAssertGreaterThan(big.count, ItemFile.maxBytes)
        let small = try InboxPictures.ready(big).get()
        XCTAssertLessThanOrEqual(small.count, ItemFile.maxBytes)
        XCTAssertEqual(ItemFile.kind(small)?.ext, "jpg")
        let heic = NSMutableData()
        if let destination = CGImageDestinationCreateWithData(heic, "public.heic" as CFString, 1, nil), let image = UIImage(data: png(64))?.cgImage {
            let gps = [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 45.0, kCGImagePropertyGPSLongitude: 9.0]] as CFDictionary
            CGImageDestinationAddImage(destination, image, gps)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            XCTAssertEqual(ItemFile.kind(heic as Data)?.ext, "heic")
            let ready = try InboxPictures.ready(heic as Data).get()
            XCTAssertEqual(ItemFile.kind(ready)?.ext, "jpg")
            let read = CGImageSourceCreateWithData(ready as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
            XCTAssertNil(read?[kCGImagePropertyGPSDictionary], "its place does not go")
        }
        guard case .failure(let problem) = InboxPictures.ready(Data("not a picture".utf8)) else { return XCTFail("taken") }
        XCTAssertEqual(problem.why, "Not a picture this takes: PNG, JPEG, GIF, WebP or HEIC.")
        desk.attach(Array(repeating: png(10), count: 5), to: "node-1/spend")
        XCTAssertEqual(desk.drafts.files["node-1/spend"]?.count, 4)
        XCTAssertEqual(desk.said["node-1/spend"]?.text, "At most 4 pictures to a message.")
        XCTAssertEqual(InboxPictures.size(ItemFile.maxBytes), "4 MB")
    }

    // MARK: - A machine that does not answer, a page

    /// Its rows stay, with their age said; nothing is green by absence.
    func testASilentMachineKeepsItsRowsAndSaysSo() async throws {
        let count = desk.rows.count
        source.answers = false
        await load()
        XCTAssertEqual(desk.rows.count, count)
        XCTAssertEqual(desk.silent, ["node-1"])
        XCTAssertEqual(desk.payload?.cantCheck, true)
        XCTAssertEqual(desk.offline("node-1/spend"), "build.example.com")
        source.answers = true
        await load()
        XCTAssertTrue(desk.silent.isEmpty)
    }

    /// Done is asked a page at a time, searched where it is kept.
    func testDoneIsReadAPageAtATime() async throws {
        let rows = source.registro.page(DoneQuery()).rows
        source.pages = [DonePage(rows: Array(rows.prefix(1)), next: "c1", total: 3), DonePage(rows: Array(rows.dropFirst()), next: nil, total: 3)]
        var looking = InboxList.Looking()
        looking.view = .done
        looking.query = "feed"
        looking.by = "you"
        desk.pages.ask(looking, desk.machines)
        await settle { self.desk.pages.hasMore }
        XCTAssertEqual(source.queries.first?.query, "feed")
        XCTAssertEqual(source.queries.first?.by, "you")
        desk.pages.more()
        await settle { !self.desk.pages.hasMore }
        XCTAssertEqual(source.queries.last?.before, "c1")
        XCTAssertEqual(Set(desk.pages.rows.map(\.id)), Set(rows.map { "node-1/" + $0.id }))
        desk.pages.ask(looking, desk.machines)
        await settle { !self.desk.pages.silent.isEmpty }
        XCTAssertEqual(desk.pages.silent, ["build.example.com"], "a machine that did not answer for its page is named")
    }

    /// A reply is news until its page is looked at.
    func testAReplyIsNewUntilLookedAt() async throws {
        let at = clock
        source.registro.write(.said(item: "spend", message: ItemMessage(id: "m1", by: "you", text: "Why?", at: at), back: nil))
        source.registro.write(.said(item: "spend", message: ItemMessage(id: "a1", by: "agent", name: "director", text: "Because.", at: at), back: true))
        await load()
        XCTAssertTrue(desk.isFresh(try row("spend")))
        XCTAssertEqual(desk.list(.init()).line(try row("spend"), fresh: true).right, "new reply")
        desk.look(try row("spend"))
        XCTAssertFalse(desk.isFresh(try row("spend")))
    }

    // MARK: - The line typed in the conversation

    func testOnlyTheirOwnKeysAreALine() {
        XCTAssertEqual(TypedKey.of([0x61]), .key(.writes))
        XCTAssertEqual(TypedKey.of(Array("è".utf8)), .key(.writes))
        XCTAssertEqual(TypedKey.of([0x0D]), .key(.enter))
        XCTAssertEqual(TypedKey.of([0x7F]), .key(.backspace))
        XCTAssertEqual(TypedKey.of([0x03]), .key(.drops))
        XCTAssertEqual(TypedKey.of([0x1B, 0x5B, 0x41]), .key(.other), "an arrow")
        XCTAssertEqual(TypedKey.of(Array("pasted words".utf8)), .foreign)
        XCTAssertEqual(TypedKey.of(Array("\u{1b}[200~pasted\u{1b}[201~".utf8)), .foreign)
        let session = TerminalSession(transport: SilentTransport())
        var lines = 0
        session.onLine = { lines += 1 }
        session.typed([0x6F]); session.typed([0x0D])
        XCTAssertEqual(lines, 0, "a terminal that is not attached tells nothing")
        session.mounted(cols: 80, rows: 24)
        session.typed([0x6F]); session.typed([0x0D])
        XCTAssertEqual(lines, 0, "nor one that has not drawn its agent yet")
        session.terminalView.feed(text: "\u{1b}[?2004h")
        session.typed([0x0D])
        XCTAssertEqual(lines, 0, "a Return with nothing typed")
        session.typed([0x6F]); session.typed([0x6B]); session.typed([0x0D])
        XCTAssertEqual(lines, 1)
        session.typed([0x6F]); session.paste("more"); session.typed([0x0D])
        XCTAssertEqual(lines, 1, "a line with a paste in it")
        session.typed(Array("hello there".utf8)); session.typed([0x0D])
        XCTAssertEqual(lines, 1, "words the keyboard put in at once")
        session.typed([0x6F]); session.press(.enter)
        XCTAssertEqual(lines, 2, "the bar's Return is a key too")
    }
}

private final class SilentTransport: TerminalTransport {
    var onOutput: (([UInt8]) -> Void)?
    var onClose: ((String?) -> Void)?
    var onNotice: ((String?) -> Void)?
    var reportsTmuxSize = false
    var sentLog: [[UInt8]] = []
    func open(cols: Int, rows: Int) {}
    func send(_ bytes: [UInt8]) {}
    func resize(cols: Int, rows: Int) {}
    func close() {}
    func park() {}
    func unpark() {}
}
