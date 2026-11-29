import XCTest

/// The Inbox on screen, every path of the approved mock's own test (inbox-mock t.py),
/// on the demo's Registro. iPhone and iPad.
final class InboxTabUITests: InboxCase {

    func testTheTabsOpenTheirPages() {
        launch(tab: false)
        XCTAssertTrue(waitFor("row.demo-api").exists, "Sessions first: the lights")
        tab("Today").tap()
        XCTAssertTrue(waitFor("today.toread").label.contains("from your digest"), element("today.toread").label)
        XCTAssertTrue(waitFor("today.weather").label.contains("rain from 15:00"), element("today.weather").label)
        XCTAssertFalse(element("today.quiet").exists, "a day with readings says nothing of an empty one")
        tab("Inbox").tap()
        XCTAssertEqual(waitFor("inbox.lead").label, "3 to decide, 8 to do, about 37 min")
        XCTAssertEqual(element("inbox.tab.todo").label, "To do, 15")
        XCTAssertEqual(element("inbox.tab.waiting").label, "Waiting, 1 did not arrive")
        tab("Sessions").tap()
        XCTAssertTrue(waitFor("row.demo-api").exists)
    }

    // held, undo, delivered, done, next
    func testAChoiceIsHeldThenTravelsThenIsDone() {
        launch("still")
        open("spend")
        button("option.cap").tap()
        waitFor("inbox.action.cancel").tap()
        waitGone("inbox.action.cancel")
        XCTAssertTrue(button("option.cap").exists, "undone before it left")
        button("option.cap").tap()
        sendNow()
        waitFor("inbox.trip.title", toSay: "director", timeout: 8)
        waitFor("inbox.trip.title", toSay: "Done at", timeout: 25)
        waitFor("inbox.message.agent", toSay: "the extra logs are off")
        button("next").tap()
        if isPad {
            XCTAssertNotEqual(waitFor("inbox.item.title").label, "Hosting: cap at 60 $ or accept 115 $?")
        } else {
            waitFor("inbox.lead")
            XCTAssertFalse(element(rowId("spend")).exists, "it is in Done")
        }
        show("done")
        XCTAssertTrue(row("spend").label.contains("Cap at 60 $"), row("spend").label)
    }

    /// The six seconds pass by themselves, with nothing pressed.
    func testTheSixSecondsPass() {
        launch("quiet")
        open("spend")
        let pressed = Date()
        button("option.ok").tap()
        waitFor("inbox.action.cancel")
        waitGone("inbox.action.cancel", timeout: 15)
        XCTAssertGreaterThan(Date().timeIntervalSince(pressed), 5)
        waitFor("inbox.message.you", toSay: "Accept 115 $")
        XCTAssertTrue(button("change").exists, "it is its machine's now")
        button("change").tap()
        waitFor("inbox.action.option.ok")
    }

    // stuck sel, retry
    func testWhatDidNotArriveIsSentAgain() {
        launch()
        show("waiting")
        XCTAssertEqual(element("inbox.lead").label, "1 did not arrive")
        open("feed")
        waitFor("inbox.trip.title", toSay: "Your answer did not arrive")
        XCTAssertTrue(waitFor("inbox.rail").label.contains("Not delivered"))
        button("retry").tap()
        waitFor("inbox.trip.title", toSay: "Done at", timeout: 25)
    }

    // check ko, give back, check ok
    func testStepsAreTickedCopiedAndChecked() {
        launch("fails,still")
        open("vtok")
        XCTAssertTrue(app.staticTexts["gh secret set HOSTING_TOKEN"].exists || element("inbox.command.1").exists, "the command, whole")
        let copy = element("inbox.copy.1")
        reach(copy, "Copy")
        copy.tap()
        XCTAssertEqual(copy.label, "Copied")
        let tick = element("inbox.tick.0")
        reach(tick, "tick")
        tick.tap()
        let ticked = NSPredicate(format: "value == 'done'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ticked, object: element("inbox.tick.0"))], timeout: 8), .completed)
        button("did").tap()
        waitFor("inbox.trip.title", toSay: "Not yet")
        XCTAssertTrue(button("did").label.contains("Done, check it"))
        button("give").tap()
        waitFor("inbox.item.sheet")
        let director = element("inbox.sheet.give.director")
        reach(director, "director")
        director.tap()
        sendNow()
        waitFor("inbox.message.agent", toSay: "I can do step 2", timeout: 20)
    }

    func testACheckThatPassesClosesIt() {
        launch()
        open("names")
        button("did").tap()
        waitFor("inbox.trip.title", toSay: "Done at", timeout: 15)
        waitFor("inbox.trip.text", toSay: "Checked, not on anyone's word.")
    }

    // gsc
    func testNamedPicturesAreChosenAndSent() {
        launch("still")
        open("gsc")
        XCTAssertFalse(button("pictures").isEnabled)
        XCTAssertTrue(element("inbox.slots.caps").label.contains("at most 4 MB"), "the caps are said before anything is sent")
        for slot in 0...1 {
            let pick = element("inbox.slot.\(slot)")
            reach(pick, "slot \(slot)")
            pick.tap()
            waitFor("inbox.slot.\(slot).test").tap()
        }
        let send = button("pictures")
        XCTAssertEqual(send.label, "Send 2 screenshots")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: send)], timeout: 5), .completed)
        send.tap()
        sendNow()
        waitFor("inbox.trip.title", toSay: "Done at", timeout: 25)
        XCTAssertGreaterThanOrEqual(app.descendants(matching: .any).matching(identifier: "inbox.picture").count, 1, "the pictures are in the conversation")
    }

    // kept, no recipient; start; question back
    func testWithNobodyToWriteToTheWordsAreKept() {
        launch("still")
        open("gmail")
        XCTAssertEqual(element("inbox.goes").label, "Nobody to write to yet: mail has no conversation.")
        write("How do I?")
        waitFor("inbox.send").tap()
        waitFor("inbox.message.state", toSay: "kept here, not sent")
        button("start").tap()
        waitFor("inbox.goes", toSay: "Goes into mail, running now.")
        button("resend").tap()
        sendNow()
        waitFor("inbox.message.agent", toSay: "I am looking and will answer here", timeout: 20)
        back()
        XCTAssertTrue(element("inbox.tab.todo").label.contains("15"), "the question is back in To do: \(element("inbox.tab.todo").label)")
    }

    // disk: given to the agent offered first, which writes back
    func testAProblemIsGivenAway() {
        launch("still")
        open("disk")
        XCTAssertEqual(button("give.keeper").label, "Give to keeper")
        button("give.keeper").tap()
        sendNow()
        waitFor("inbox.message.agent", toSay: "I can free 53 GB", timeout: 20)
        back()
        XCTAssertFalse(row("disk").label.contains("new reply"), "looked at: no news any more")
    }

    // later, woken
    func testNotNowOffersTheWindowsEndFirst() {
        launch()
        open("mig")
        button("snooze").tap()
        waitFor("inbox.item.sheet")
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'inbox.sheet.snooze.'")).firstMatch
        reach(first, "the window's choice")
        XCTAssertTrue(first.label.contains("22:00") && first.label.contains("after the final"), first.label)
        first.tap()
        waitFor("inbox.trip.title", toSay: "Back tonight 22:00")
        button("wake").tap()
        waitFor("inbox.action.did")
    }

    // off -> stuck (an hour in the engine); resume -> done
    func testAConversationAtRestIsStartedFromTheItem() {
        launch("still")
        open("prs")
        XCTAssertEqual(element("inbox.goes").label, "blog is not running: it gets this when it starts.")
        button("option.m").tap()
        sendNow()
        waitFor("inbox.trip.title", toSay: "blog is not running: it waits for it", timeout: 15)
        button("resume").tap()
        waitFor("inbox.trip.title", toSay: "Done at", timeout: 25)
        waitFor("inbox.trip.text", toSay: "Merged #442 and #443")
    }

    // settled in conv: the conversation opened from an item, the way back
    func testTheConversationOpensWithTheWayBack() {
        launch("quiet")
        open("chk")
        waitFor("inbox.item.conversation").tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN {'screen.terminal', 'screen.reading', 'reading.screen'}"))
            .firstMatch.waitForExistence(timeout: 10) || element("terminal.read").exists, "the conversation is open")
        let strip = waitFor("inbox.back")
        XCTAssertTrue(isPad || strip.label.contains("Replace our checks' secret"), strip.label)
        strip.tap()
        XCTAssertEqual(waitFor("inbox.item.title").label, "Replace our checks' secret")
        // The tab's own way to the sessions has no item over it.
        back()
        tab("Sessions").tap()
        XCTAssertFalse(element("inbox.back").exists)
    }

    /// The conversation left by a link, its keyboard up, and found again: the kept
    /// terminal's view goes to a new controller (a hang, with its stack, 29 November).
    func testAConversationLeftByALinkIsFoundAgain() {
        launch("quiet")
        open("chk")
        waitFor("inbox.item.conversation").tap()
        waitFor("inbox.back")
        app.open(URL(string: "lampboard://today")!)
        waitGone("inbox.back")
        tab("Sessions").tap()
        waitFor("screen.terminal", timeout: 20)
    }

    // search 2, reopen
    func testDoneIsSearchedAndReopened() {
        launch("quiet")
        show("done")
        XCTAssertEqual(element("inbox.lead").label, "Kept for good, nothing is deleted")
        let field = waitFor("inbox.search")
        field.tap()
        field.typeText("borders")
        waitGone(rowId("d2"))
        XCTAssertTrue(row("d3").exists)
        row("d3").tap()
        waitFor("inbox.trip.title", toSay: "Done at")
        XCTAssertEqual(element("inbox.trip.aside").label, "says site", "only its agent's word, and said to be")
        button("reopen").tap()
        waitGone("inbox.action.reopen")
        back()
        show("todo")
        XCTAssertTrue(row("d3").exists)
    }

    func testDoneByWhom() {
        launch("quiet")
        show("done")
        waitFor("inbox.by.others").tap()
        waitGone(rowId("d2"))
        XCTAssertTrue(row("told").exists)
        waitFor("inbox.by.you").tap()
        waitGone(rowId("told"))
    }

    // prior; offline kept
    func testADecisionAlreadyTakenStands() {
        launch()
        open("trial")
        XCTAssertTrue(waitFor("inbox.item.prior").exists)
        button("prior").tap()
        waitFor("inbox.trip.title", toSay: "Sending to blog in")
    }

    func testOfflineTheWordsAreKeptAndSaid() {
        launch("offline")
        open("trial")
        XCTAssertTrue(element("inbox.goes").label.contains("build.example.com does not answer. What you write is kept here and not sent."), element("inbox.goes").label)
        button("prior").tap()
        waitFor("inbox.message.state", toSay: "kept here, not sent")
        back()
        XCTAssertTrue(element("inbox.tab.todo").label.contains("15"), "nothing left To do")
    }

    // phone send
    func testWordsFromThePhoneWait() {
        launch("quiet,still")
        open("login")
        write("ok")
        waitFor("inbox.send").tap()
        waitFor("inbox.trip.title", toSay: "Sending to blog in")
        waitFor("inbox.message.state", toSay: "from iPhone, sending")
        back()
        show("waiting")
        XCTAssertTrue(row("login").label.contains("ok"), row("login").label)
    }

    // ask again; accept; told
    func testNoWordBackIsAskedAgain() {
        launch()
        show("waiting")
        let fold = waitFor("inbox.fold")
        XCTAssertTrue(fold.label.contains("No word back · 1"), fold.label)
        fold.tap()
        open("d1")
        waitFor("inbox.trip.title", toSay: "No word back from site")
        waitFor("inbox.trip.text", toSay: "Nobody said it is done, so it is not called done.")
        button("retry").tap()
        waitFor("inbox.trip.title", toSay: "Done at", timeout: 25)
    }

    func testWhatWaitsForACheckIsAccepted() {
        launch("quiet")
        show("waiting")
        open("yt")
        waitFor("inbox.trip.title", toSay: "Waiting for a check")
        XCTAssertTrue(button("link").exists)
        button("acceptUnverified").tap()
        waitGone("inbox.action.acceptUnverified")
    }

    func testWhatWasToldIsUndone() {
        launch("quiet")
        show("done")
        open("told")
        waitFor("inbox.trip.title", toSay: "Decided for you at")
        button("undo").tap()
        waitGone("inbox.action.undo")
    }

    // details, related, more
    func testDetailsRelatedAndMore() {
        launch("quiet")
        open("vtok")
        let related = element("inbox.item.related")
        reach(related, "related")
        XCTAssertEqual(related.label, "Replace our checks' secret")
        let details = element("inbox.item.details")
        reach(details, "Details")
        details.tap()
        XCTAssertTrue(waitFor("inbox.item.details.list").exists)
        reach(related, "related")
        related.tap()
        waitFor("inbox.item.title", toSay: "Replace our checks' secret")
        button("more").tap()
        let join = element("inbox.sheet.join")
        reach(join, "Same as another item")
        join.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'inbox.sheet.join.'")).firstMatch.waitForExistence(timeout: 5))
    }

    func testAProjectsItemsOnly() {
        launch("quiet")
        waitFor("inbox.project").tap()
        waitFor("inbox.project.blog").tap()
        waitGone(rowId("spend"))
        XCTAssertTrue(row("prs").exists)
        XCTAssertTrue(element("inbox.tab.todo").label.contains("15"), "the badge is all of To do, whatever is looked at")
    }

    /// The answers without opening the item, by a long press; and a swipe puts it off.
    func testALongPressAnswersAndASwipePutsOff() {
        launch("quiet")
        row("spend").press(forDuration: 1.2)
        let choice = app.buttons["Cap at 60 $ (agent's proposal)"]
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "the answers, on a long press")
        choice.tap()
        show("waiting")
        XCTAssertTrue(row("spend").label.contains("sending") || row("spend").label.contains("sent") || row("spend").label.contains("with its agent"), row("spend").label)
        show("todo")
        row("ads").swipeLeft()
        let tomorrow = app.buttons["Tomorrow 9:00"]
        XCTAssertTrue(tomorrow.waitForExistence(timeout: 5))
        tomorrow.tap()
        waitGone(rowId("ads"))
        show("waiting")
        XCTAssertTrue(row("ads").label.contains("tomorrow 09:00"), row("ads").label)
    }

    // MARK: - The duties

    /// The question changes while an answer to it is held: it does not leave.
    func testAQuestionThatChangesWhileHeld() {
        launch("quiet,anew")
        open("spend")
        button("option.cap").tap()
        waitFor("inbox.item.said", toSay: "The question changed after you read it", timeout: 8)
        XCTAssertEqual(element("inbox.item.title").label, "Hosting: cap at 80 $ or accept 130 $?")
        XCTAssertEqual(element("inbox.field").value as? String, "Cap at 60 $", "the words are back in the field")
        XCTAssertFalse(element("inbox.action.cancel").exists)
    }

    /// Another device answers while this one holds its own.
    func testAnotherDeviceAnswersWhileHeld() {
        launch("quiet,elsewhere")
        open("spend")
        button("option.cap").tap()
        waitFor("inbox.item.said", toSay: "You answered it from another device meanwhile", timeout: 8)
        XCTAssertFalse(element("inbox.action.cancel").exists)
    }

    /// The app is killed in the six seconds: nothing went, the words are in the field.
    func testAKillInTheSixSeconds() {
        launch("quiet,still")
        open("login")
        write("ok then")
        waitFor("inbox.send").tap()
        waitFor("inbox.action.cancel")
        app.terminate()
        launch("quiet,still", reset: false)
        XCTAssertTrue(element("inbox.tab.todo").label.contains("15"), "nothing was sent")
        open("login")
        XCTAssertEqual(element("inbox.field").value as? String, "ok then")
        XCTAssertFalse(element("inbox.message.you").exists)
    }

    /// The link goes while it leaves, and it had arrived: found, not sent twice.
    func testAnAnswerCutOffThatArrived() {
        launch("quiet,cut,still")
        open("spend")
        button("option.cap").tap()
        sendNow()
        waitFor("inbox.item.said", toSay: "It had arrived.", timeout: 10)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "inbox.message.you").count, 1, "one answer")
    }

    /// A lampd of 2.6 takes what it takes, and what it does not is said.
    func testAnOlderLampd() {
        launch("quiet,older")
        open("spend")
        XCTAssertTrue(button("option.cap").exists)
        XCTAssertFalse(element("inbox.attach").exists, "no pictures there")
        XCTAssertFalse(element("inbox.action.more").exists && element("inbox.sheet.join").exists)
        write("Cap it")
        waitFor("inbox.send").tap()
        waitFor("inbox.trip.title", toSay: "Sending to")
    }

    /// Not paired to act: words, and nothing to press that sends.
    func testAPhoneThatMayOnlyRead() {
        launch("unpaired")
        open("spend")
        XCTAssertEqual(element("inbox.goes").label, "This machine takes answers only with its action key paired.")
        XCTAssertFalse(element("inbox.action.option.cap").exists)
        XCTAssertFalse(element("inbox.field").isEnabled)
    }

    /// `lampboard://inbox/<source>/<item>`: what a notification opens.
    func testALinkOpensTheItem() {
        launch(arguments: ["-open-url", "lampboard://inbox/demo-build/feed"], tab: false)
        XCTAssertEqual(waitFor("inbox.item.title").label, "Paid live feed: do we pay it?")
    }

    /// Settings: the language agents write in.
    func testTheLanguageIsChosen() {
        launch(tab: false)
        waitFor("bar.more").tap()
        app.buttons["Settings"].firstMatch.tap()
        let picker = element("settings.agentLanguage")
        for _ in 0..<5 where !(picker.exists && picker.isHittable) { app.swipeUp() }
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertTrue(picker.label.contains("Language agents write to you in"), picker.label)
    }

    /// The largest letters: the page is whole, each button reachable, nothing cut.
    func testTheLargestLetters() {
        launch("quiet", arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(row("spend").label.contains("Hosting: cap at 60 $"))
        open("spend")
        let window = app.windows.firstMatch.frame
        for id in ["option.cap", "option.ok", "snooze"] {
            let found = button(id)
            XCTAssertGreaterThanOrEqual(found.frame.minX, window.minX - 1, "\(id) is cut at the left")
            XCTAssertLessThanOrEqual(found.frame.maxX, window.maxX + 1, "\(id) is cut at the right")
        }
        XCTAssertTrue(element("inbox.field").isHittable, "the field is there")
        XCTAssertTrue(element("inbox.send").isHittable)
    }
}
