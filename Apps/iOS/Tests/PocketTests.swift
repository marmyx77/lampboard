import LampBoardCore
import XCTest
@testable import LampBoardMobile

/// A project's pages (mock 8): what is asked before a thing is done, what leaves the
/// phone and what does not, what is said after.
@MainActor
final class PocketTests: XCTestCase {

    private var source = ScriptedPocket()
    private var desk: PocketDesk!

    override func setUp() async throws {
        source = ScriptedPocket()
        desk = PocketDesk(source: source)
        await desk.load("shop")
    }

    private func settle(_ until: () -> Bool) async {
        for _ in 0..<400 where !until() { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    func testPausingARoleAtWorkIsAskedFirst() async {
        desk.press(.pause("coder"), in: "shop")
        XCTAssertEqual(desk.question?.text, "Pausing coder stops «Checkout».")
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(source.asked, [], "nothing leaves before the yes")
        desk.confirm()
        await settle { !self.source.asked.isEmpty }
        XCTAssertEqual(source.asked, [.pause("coder")])
        await settle { self.desk.toast != nil }
        XCTAssertEqual(desk.toast?.text, "coder paused")
        XCTAssertEqual(desk.toast?.undo, .resume("coder"))
    }

    func testPausingARoleAtRestIsNotAsked() async {
        desk.press(.pause("writer"), in: "shop")
        XCTAssertNil(desk.question)
        await settle { !self.source.asked.isEmpty }
        XCTAssertEqual(source.asked, [.pause("writer")])
    }

    func testStopIsOnePress() async {
        desk.press(.stop(task: "t1"), in: "shop")
        XCTAssertNil(desk.question)
        await settle { !self.source.asked.isEmpty }
        XCTAssertEqual(source.asked, [.stop(task: "t1")])
        XCTAssertEqual(source.faces, 0)
    }

    func testARefusedFaceSendsNothing() async {
        source.known = false
        desk.press(.raise("qa", thousands: 900), in: "shop")
        await settle { self.desk.face == .refused }
        XCTAssertEqual(source.faces, 1)
        XCTAssertEqual(source.asked, [])
        XCTAssertNil(desk.toast)
        XCTAssertFalse(desk.doing, "the next press is taken")
        desk.closeFace()
        XCTAssertNil(desk.face)
    }

    func testTheFaceIsAskedEachTime() async {
        for count in 1...2 {
            desk.press(.raise("qa", thousands: 900), in: "shop")
            await settle { self.source.asked.count == count && !self.desk.doing }
        }
        XCTAssertEqual(source.faces, 2)
        XCTAssertEqual(desk.toast?.text, "Raised. Still paused by you")
        desk.press(.resume("qa"), in: "shop")
        await settle { self.source.asked.count == 3 }
        XCTAssertEqual(source.faces, 2, "nothing else asks it")
    }

    func testTwoPressesAtOnceAreOne() async {
        source.slow = true
        desk.press(.runNow("writer"), in: "shop")
        await settle { self.desk.doing }
        desk.press(.runNow("writer"), in: "shop")
        source.slow = false
        await settle { !self.desk.doing }
        XCTAssertEqual(source.asked, [.runNow("writer")])
    }

    func testARefusalIsSaidAndNothingIsClaimed() async {
        source.refusal = "lab does not answer"
        desk.press(.resume("qa"), in: "shop")
        await settle { self.desk.toast != nil }
        XCTAssertEqual(desk.toast?.text, "Not done: lab does not answer")
        XCTAssertNil(desk.toast?.undo)
    }

    func testUndoAsksTheOppositeAndHasNoUndoOfItsOwn() async {
        desk.press(.takeOut(task: "t2"), in: "shop")
        await settle { self.desk.toast != nil }
        desk.undo(in: "shop")
        await settle { self.source.asked.count == 2 && !self.desk.doing }
        XCTAssertEqual(source.asked, [.takeOut(task: "t2"), .putBack(task: "t2")])
        XCTAssertNil(desk.toast)
    }

    func testAGoalChangedMeanwhileIsNotSaved() async {
        var draft = Pocket.GoalDraft(source.goal)
        draft.text = "Another"
        source.refusal = "the goal was changed meanwhile"
        let saved = await desk.save(draft, in: "shop")
        XCTAssertFalse(saved)
        XCTAssertEqual(desk.toast?.text, "Not saved: the goal was changed meanwhile")
        XCTAssertEqual(source.revisions, [4], "the revision it was read at goes with it")
        source.refusal = nil
        let second = await desk.save(draft, in: "shop")
        XCTAssertTrue(second)
    }

    func testADraftThatIsWrongDoesNotLeave() async {
        let saved = await desk.save(Pocket.GoalDraft(), in: "shop")
        XCTAssertFalse(saved)
        XCTAssertEqual(source.revisions, [])
    }

    func testAMachineThatSaysNothingKeepsWhatWasRead() async {
        source.silent = true
        await desk.load("shop")
        XCTAssertNotNil(desk.project("shop"))
    }

    // MARK: - The demo

    func testTheDemoStopsARunOnlyWhenItHasEnded() async {
        let demo = DemoPocket(day: Date(), how: ["on"], speed: 40)
        let desk = PocketDesk(source: demo)
        await desk.load("shop")
        await desk.go(.stop(task: "checkout"), words: "", in: "shop")
        XCTAssertNotNil(desk.role("coder", in: "shop")?.run?.stopAsked)
        await settle { desk.role("coder", in: "shop")?.run == nil }
        XCTAssertEqual(desk.role("coder", in: "shop")?.ended?.title.hasPrefix("Stopped by you at"), true)
    }

    func testTheDemoRunThatDoesNotEndIsNotCalledStopped() async {
        let desk = PocketDesk(source: DemoPocket(day: Date(), how: ["noend"], speed: 40))
        await desk.load("shop")
        await desk.go(.stop(task: "checkout"), words: "", in: "shop")
        await settle { desk.role("coder", in: "shop")?.run?.didNotEnd == true }
        XCTAssertEqual(desk.role("coder", in: "shop")?.run?.didNotEnd, true)
    }

    func testTheDemoRaisesTheCapAndLeavesThePersonsPause() async {
        let desk = PocketDesk(source: DemoPocket(day: Date(), how: ["on"], speed: 40))
        await desk.load("shop")
        await desk.go(.raise("qa", thousands: 900), words: "", in: "shop")
        XCTAssertEqual(desk.role("qa", in: "shop")?.holds, [.manual])
        XCTAssertEqual(desk.role("qa", in: "shop")?.cap?.limit, 900)
        await desk.go(.raise("qa", thousands: 500), words: "", in: "shop")
        XCTAssertEqual(desk.role("qa", in: "shop")?.cap?.limit, 900, "under what is spent it is refused")
    }

    func testTheDemoPausesAllAndResumesOnlyThose() async {
        let desk = PocketDesk(source: DemoPocket(day: Date(), how: ["on"], speed: 40))
        await desk.load("shop")
        await desk.go(.pauseAll, words: "", in: "shop")
        XCTAssertEqual(desk.role("writer", in: "shop")?.holds, [.manual])
        XCTAssertEqual(desk.role("photos", in: "shop")?.holds, [])
        await desk.go(.resumeAll, words: "", in: "shop")
        XCTAssertEqual(desk.role("writer", in: "shop")?.holds, [])
        XCTAssertEqual(desk.role("qa", in: "shop")?.holds, [.manual, .cap], "paused alone, it stays")
    }

    func testTheDemosProposalIsRefusedAndTakenBack() async {
        let desk = PocketDesk(source: DemoPocket(day: Date(), how: ["on"], speed: 40))
        await desk.load("shop")
        await desk.go(.notAdded(item: "add-growth"), words: "", in: "shop")
        XCTAssertNil(desk.role("growth", in: "shop"))
        desk.undo(in: "shop")
        await settle { desk.role("growth", in: "shop") != nil }
        XCTAssertNotNil(desk.role("growth", in: "shop")?.proposal)
    }

    func testWithMachineAwayTheDemoRefuses() async {
        let desk = PocketDesk(source: DemoPocket(day: Date(), how: ["offline"], speed: 40))
        await desk.load("shop")
        await desk.go(.resume("qa"), words: "", in: "shop")
        XCTAssertEqual(desk.toast?.text, "Not done: lab does not answer")
    }

    // MARK: - The ways in

    func testTheWayInIsThereOnlyWhereSomethingAnswers() {
        XCTAssertNil(LaunchOptions.parse(["app", "-demo"]).demoProject.first)
        XCTAssertEqual(LaunchOptions.parse(["app", "-demo-project", "on,quiet"]).demoProject, ["on", "quiet"])
    }

    func testTheLinks() {
        func place(_ text: String) -> PocketPlace? { URL(string: text).flatMap(DeepLink.place(of:)) }
        XCTAssertEqual(place("lampboard://project/shop"), .project("shop"))
        XCTAssertEqual(place("lampboard://project/shop/coder"), .role("coder", in: "shop"))
        XCTAssertEqual(place("lampboard://usage"), .usage(from: nil))
        for text in ["lampboard://project", "lampboard://project/a/b/c", "lampboard://project/..%2Fx", "lampboard://usage/x", "https://project/shop", "lampboard://session/x"] {
            XCTAssertNil(place(text), text)
        }
    }
}

@MainActor
private final class ScriptedPocket: PocketSource {
    var changed: (() -> Void)?
    var now = Date()
    var heads: [PocketHead] = []
    var asked: [Pocket.Verb] = []
    var revisions: [Int] = []
    var faces = 0
    var known = true
    var silent = false
    var slow = false
    var refusal: String?
    let goal = Pocket.Goal(text: "Sell", measure: "orders", current: 1, target: 2, revision: 4)

    func project(_ name: String) async -> PocketProject? {
        if silent { return nil }
        let machine = Pocket.Machine(id: "lab", name: "lab", mark: "L")
        let roles = [Pocket.Role("coder", machine: "lab", run: .init(id: "t1#1", task: "t1", title: "Checkout")), Pocket.Role("writer", machine: "lab"),
                     Pocket.Role("qa", machine: "lab", holds: [.manual, .cap], cap: .init(limit: 600, spent: 600, reached: true, incident: "i"))]
        return PocketProject(name: name, about: [], machines: [machine], goal: goal, team: .ready(PocketTeam(roles: roles)), usage: .failed, routines: .ready([]))
    }

    func usage(_ period: Pocket.Period) async -> PocketRead<Pocket.Usage> { .failed }
    func log(_ run: String, earlier: Bool) async -> PocketLog? { nil }
    func instructions(_ role: String, in project: String) async -> PocketFile? { nil }
    func runs(_ role: String, in project: String) async -> [PocketEntry]? { nil }
    func changes(_ role: String, in project: String) async -> [PocketEntry]? { nil }
    func history(_ routine: String, in project: String) async -> [PocketEntry]? { nil }

    func act(_ verb: Pocket.Verb, words: String, in project: String) async throws {
        while slow { try? await Task.sleep(nanoseconds: 5_000_000) }
        if let refusal { throw PocketRefusal(words: refusal) }
        asked.append(verb)
    }

    func save(_ goal: Pocket.GoalDraft, revision: Int, in project: String) async throws {
        revisions.append(revision)
        if let refusal { throw PocketRefusal(words: refusal) }
    }

    func face() async -> Bool {
        faces += 1
        return known
    }
}
