import Foundation
import LampBoardCore
import TestKit

/// «Log in on <machine>» after a refused paste (E-N3): the machine's answer is still open, with
/// no page in it; the page and the code's field stay where the person was.
enum LoginPageSuite {
    static let page = "https://claude.ai/oauth/authorize?code=true&client_id=example"

    static let suite = TestSuite("Logging a machine in keeps its page", [
        TestCase("E-N3 a refused paste keeps the sign-in page and the code's field; the end of the sign-in clears them") { t in
            let started = LoginPlace().after(LoginAnswer(id: "a", session: "s1", state: .open, url: page, words: "Open the page"))
            t.expectEqual(started, LoginPlace(session: "s1", page: page))
            t.expect(started.asksCode, "the code's field shows")
            // An sk-ant key pasted, or a wrong code: open still, no url said again.
            let refused = started.after(LoginAnswer(id: "b", state: .open, words: "That is an API key, not the code from the page"))
            t.expectEqual(refused, started, "the same page and session")
            t.expect(refused.asksCode)
            let done = refused.after(LoginAnswer(id: "c", session: "s1", state: .signedIn, words: "Signed in"))
            t.expectEqual(done, LoginPlace())
            t.expect(!done.asksCode)
            t.expectEqual(started.after(LoginAnswer(id: "d", state: .failed, words: "no")), LoginPlace())
        },
    ])
}
