import CryptoKit
import XCTest

/// The app against `lampd` (W3b of the mobile plan): two fake Linux machines
/// from Scripts/lampd-node.sh, with this run's keys authorised by `lampd devices
/// add` as the owner of a machine does it (gesture 17).
///
///   live    lampd's service runs; one session changes every few seconds
///   files   lampd is installed and its service stopped
///
/// What holds: the lights come through the read key and never ask for Face ID
/// (on the simulator, the action key's unlocks are counted: each would be a
/// prompt on a phone); a live machine is heard as it changes; a stopped service
/// says «reading files»; a read key the machine does not know falls back to the
/// action key and says so.
///
/// Skipped unless the run names the nodes (`lampd-node.sh env`, passed on by
/// Scripts/remote-test.sh as `TEST_RUNNER_…`).
final class LampDNodeUITests: LampDNodeCase {

    /// What the row of the session in tmux «api» says now, or that it is not shown.
    private func apiRow() -> String {
        let row = rows.matching(NSPredicate(format: "label CONTAINS 'api'")).firstMatch
        return row.exists ? row.label : "absent"
    }

    // MARK: -

    /// lampd's service runs: the machine is live through the read key, it is heard
    /// as it changes with no pull, and Face ID is never asked.
    func testLampdIsHeardLiveThroughTheReadKeyWithoutFaceID() throws {
        launch()
        addMachine("Live node", port: node["LIVE_PORT"]!)
        waitFor("machineDetail.status", toSay: "Connected · live", timeout: 60)
        waitFor("machineDetail.faceIdAsks", toSay: "Action key used 0 times · Face ID asked 0 times", timeout: 5)

        // Gesture 17 as the screen gives it: one line with this phone's two keys.
        let gesture = reveal("machineDetail.gesture").label
        XCTAssertTrue(gesture.hasPrefix("lampd devices add --name '"), gesture)
        let readKey = reveal("machineDetail.readKey").label
        let actionKey = reveal("machineDetail.actionKey").label
        XCTAssertTrue(readKey.hasPrefix("ecdsa-sha2-nistp256 ") && actionKey.hasPrefix("ecdsa-sha2-nistp256 "))
        XCTAssertNotEqual(readKey, actionKey, "two keys")
        XCTAssertTrue(gesture.contains("--read '\(readKey)'"), gesture)
        XCTAssertTrue(gesture.contains("--action '\(actionKey)'"), gesture)
        shot("lampd-machine")
        backToLights()

        // The rows, and no notice: nothing is read from the files over ssh here.
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the node's sessions as rows")
        sleep(2)
        XCTAssertFalse(notice.exists && notice.label.contains("session files"), notice.label)
        XCTAssertFalse(notice.exists && notice.label.contains("reading files"), notice.label)
        shot("lampd-lights")

        // Heard as it changes: the node flips the session in «api» every six
        // seconds, lampd looks every five, and nobody touches the screen.
        var seen = [apiRow()]
        let deadline = Date().addingTimeInterval(40)
        while seen.count < 3, Date() < deadline {
            sleep(1)
            let now = apiRow()
            if now != seen.last { seen.append(now) }
        }
        XCTAssertGreaterThanOrEqual(seen.count, 3, "the row changed on its own twice: \(seen)")

        // And still no Face ID after all of it.
        waitFor("bar.more").tap()
        app.buttons["Settings"].firstMatch.tap()
        waitFor("settings.machine.Live node").tap()
        waitFor("machineDetail.faceIdAsks", toSay: "Action key used 0 times · Face ID asked 0 times", timeout: 5)
    }

    /// lampd's service is stopped: lampd v1-stdio reads the files itself, the
    /// strip says «reading files», and Face ID is never asked.
    func testAStoppedServiceSaysReadingFilesAndStillAsksNoFaceID() throws {
        launch()
        addMachine("Files node", port: node["FILES_PORT"]!)
        waitFor("machineDetail.status", toSay: "Connected · reading files", timeout: 60)
        waitFor("machineDetail.faceIdAsks", toSay: "Action key used 0 times · Face ID asked 0 times", timeout: 5)
        backToLights()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the lights, read from the files")
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "the strip says how they are read")
        XCTAssertTrue(notice.label.contains("reading files"), notice.label)
        shot("lampd-reading-files")
    }

    /// A read key the machine never authorised: the lights come with the action
    /// key, as before lampd, and the strip says why instead of being silent.
    func testAReadKeyTheMachineDoesNotKnowFallsBackAndSaysSo() throws {
        let stranger = P256.Signing.PrivateKey().rawRepresentation.base64EncodedString()
        launch(readKey: stranger)
        addMachine("Live node", port: node["LIVE_PORT"]!)
        waitFor("machineDetail.status", toSay: "lights from session files", timeout: 90)
        waitFor("machineDetail.status", toSay: "read key", timeout: 5)
        XCTAssertFalse(element("machineDetail.faceIdAsks").label.contains("Action key used 0 times"),
                       "read with the action key, as before lampd")
        backToLights()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the lights, read with the action key")
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        XCTAssertTrue(notice.label.contains("does not take this phone's read key"), notice.label)
        shot("lampd-read-key-refused")
    }
}
