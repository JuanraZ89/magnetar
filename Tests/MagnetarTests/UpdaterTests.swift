@testable import Magnetar
import Sparkle
import XCTest

@MainActor final class UpdaterTests: XCTestCase {
    private let release = Updater.Release(version: "2.0", notes: ["Something"])
    private var defaults: UserDefaults!
    private let suite = "magnetar-updater-tests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    func testEachVersionInterruptsOnceAndThenWaits() {
        let updater = Updater()
        var choices: [SPUUserUpdateChoice] = [], shown: [Bool] = []
        updater.present = { shown.append($0) }

        updater.found(release, wasAsked: false, defaults: defaults) { choices.append($0) }
        XCTAssertEqual(updater.phase, .found)
        XCTAssertEqual(shown, [true])
        XCTAssertEqual(choices, [], "Nothing happens until the person chooses")

        updater.later()
        XCTAssertEqual(choices, [.dismiss])
        XCTAssertEqual(shown, [true, false])
        XCTAssertEqual(updater.phase, .idle)
        XCTAssertEqual(updater.news, release, "It stays in the sidebar")

        updater.found(release, wasAsked: false, defaults: defaults) { choices.append($0) }
        XCTAssertEqual(choices, [.dismiss, .dismiss])
        XCTAssertEqual(shown, [true, false], "The same version does not interrupt twice")

        updater.found(release, wasAsked: true, defaults: defaults) { choices.append($0) }
        XCTAssertEqual(updater.phase, .found, "Asking always gets an answer")
        updater.accept()
        updater.accept()
        XCTAssertEqual(choices, [.dismiss, .dismiss, .install], "One answer, however many clicks")
        XCTAssertEqual(updater.phase, .downloading(nil))
    }

    func testDownloadCanBeCancelledAndNothingFoundIsSaid() {
        let updater = Updater()
        var cancelled = 0, acknowledged = 0
        updater.pretend(.found, release)
        updater.showDownloadInitiated { cancelled += 1 }
        updater.showDownloadDidReceiveExpectedContentLength(200)
        updater.showDownloadDidReceiveData(ofLength: 50)
        XCTAssertEqual(updater.phase, .downloading(0.25))
        updater.later()
        XCTAssertEqual(cancelled, 1)
        XCTAssertEqual(updater.phase, .idle)

        updater.pretend(.looking)
        updater.showUpdateNotFoundWithError(CocoaError(.userCancelled)) { acknowledged += 1 }
        updater.dismissUpdateInstallation()
        XCTAssertEqual(acknowledged, 1)
        XCTAssertEqual(updater.phase, .latest, "The answer stays on screen until it is closed")
    }

    func testNotesLoseTheirDashes() {
        XCTAssertEqual(Updater.notes("\n- One thing.\n* Another.\n\nAnd a line."), ["One thing.", "Another.", "And a line."])
        XCTAssertEqual(Updater.notes(nil), [])
    }
}
