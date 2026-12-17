import XCTest
@testable import ATVRemoteMapper

final class RemoteButtonGestureTests: XCTestCase {
    func testSingleClickWaitsForDoubleWindow() {
        var gesture = RemoteButtonGesture(allowsDoubleClick: true)
        XCTAssertEqual(gesture.handle(.down, at: 0), [])
        XCTAssertEqual(gesture.handle(.up, at: 0.05), [])
        XCTAssertEqual(gesture.handle(.timer, at: 0.34), [])
        XCTAssertEqual(gesture.handle(.timer, at: 0.36), [.singleClick])
        XCTAssertEqual(gesture.handle(.timer, at: 1), [])
        XCTAssertTrue(gesture.isIdle)
    }

    func testDoubleClickNeverEmitsSingleOrLong() {
        var gesture = RemoteButtonGesture(allowsDoubleClick: true)
        XCTAssertEqual(gesture.handle(.down, at: 0), [])
        XCTAssertEqual(gesture.handle(.up, at: 0.05), [])
        XCTAssertEqual(gesture.handle(.down, at: 0.2), [])
        XCTAssertEqual(gesture.handle(.up, at: 0.25), [.doubleClick])
        XCTAssertEqual(gesture.handle(.timer, at: 0.55), [])
        XCTAssertEqual(gesture.handle(.timer, at: 0.75), [])
        XCTAssertTrue(gesture.isIdle)
    }

    func testLongPressFiresOnceAndReleases() {
        var gesture = RemoteButtonGesture(allowsDoubleClick: true)
        XCTAssertEqual(gesture.handle(.down, at: 0), [])
        XCTAssertEqual(gesture.handle(.timer, at: 0.54), [])
        XCTAssertEqual(gesture.handle(.timer, at: 0.55), [.longPress])
        XCTAssertNil(gesture.nextDeadline)
        XCTAssertEqual(gesture.handle(.timer, at: 2), [])
        XCTAssertEqual(gesture.handle(.up, at: 2.1), [.longRelease])
        XCTAssertEqual(gesture.handle(.timer, at: 3), [])
    }

    func testOldPressTimerCannotPromoteSecondPressEarly() {
        var gesture = RemoteButtonGesture(allowsDoubleClick: true)
        _ = gesture.handle(.down, at: 0)
        _ = gesture.handle(.up, at: 0.2)
        _ = gesture.handle(.down, at: 0.3)
        XCTAssertEqual(gesture.handle(.timer, at: 0.55), [])
        XCTAssertEqual(gesture.handle(.up, at: 0.6), [.doubleClick])
    }

    func testSecondPressHoldWinsOverPendingClick() {
        var gesture = RemoteButtonGesture(allowsDoubleClick: true)
        _ = gesture.handle(.down, at: 0)
        _ = gesture.handle(.up, at: 0.1)
        _ = gesture.handle(.down, at: 0.2)
        XCTAssertEqual(gesture.handle(.timer, at: 0.4), [])
        XCTAssertEqual(gesture.handle(.timer, at: 0.76), [.longPress])
        XCTAssertEqual(gesture.handle(.up, at: 0.8), [.longRelease])
        XCTAssertEqual(gesture.handle(.timer, at: 2), [])
    }

    func testSeparateClicksStaySeparateEvenIfTimerWasDelayed() {
        var gesture = RemoteButtonGesture(allowsDoubleClick: true)
        _ = gesture.handle(.down, at: 0)
        _ = gesture.handle(.up, at: 0.05)
        XCTAssertEqual(gesture.handle(.down, at: 0.5), [.singleClick])
        XCTAssertEqual(gesture.handle(.up, at: 0.6), [])
        XCTAssertEqual(gesture.handle(.timer, at: 1), [.singleClick])
    }

    func testCancelForOKScrollSuppressesClickAndLong() {
        var gesture = RemoteButtonGesture(allowsDoubleClick: true)
        _ = gesture.handle(.down, at: 0)
        XCTAssertEqual(gesture.handle(.cancel, at: 0.1), [])
        XCTAssertEqual(gesture.handle(.timer, at: 0.6), [])
        XCTAssertEqual(gesture.handle(.up, at: 0.7), [])
        XCTAssertTrue(gesture.isIdle)
    }

    func testDisconnectCancelsPendingClickAndReleasesHeldAction() {
        var gesture = RemoteButtonGesture(allowsDoubleClick: true)
        _ = gesture.handle(.down, at: 0)
        _ = gesture.handle(.up, at: 0.1)
        XCTAssertEqual(gesture.handle(.cancel, at: 0.2), [])
        XCTAssertEqual(gesture.handle(.timer, at: 1), [])
        _ = gesture.handle(.down, at: 2)
        XCTAssertEqual(gesture.handle(.timer, at: 3), [.longPress])
        XCTAssertEqual(gesture.handle(.cancel, at: 3.1), [.longRelease])
        XCTAssertEqual(gesture.handle(.cancel, at: 3.2), [])
    }

    func testButtonsWithoutDoubleClickStillRespondImmediately() {
        var gesture = RemoteButtonGesture(allowsDoubleClick: false)
        _ = gesture.handle(.down, at: 0)
        XCTAssertEqual(gesture.handle(.up, at: 0.1), [.singleClick])
        _ = gesture.handle(.down, at: 0.2)
        XCTAssertEqual(gesture.handle(.up, at: 0.3), [.singleClick])
    }

    func testSiriHoldLifecycleAndDelayedTimer() {
        var gesture = RemoteButtonGesture(allowsDoubleClick: false)
        _ = gesture.handle(.down, at: 0)
        XCTAssertEqual(gesture.handle(.up, at: 0.7), [.longPress, .longRelease])
        XCTAssertEqual(gesture.handle(.timer, at: 1), [])
    }

    func testDuplicateDownDoesNotRestartHoldClock() {
        var gesture = RemoteButtonGesture(allowsDoubleClick: true)
        _ = gesture.handle(.down, at: 0)
        XCTAssertEqual(gesture.handle(.down, at: 0.3), [])
        XCTAssertEqual(gesture.handle(.timer, at: 0.55), [.longPress])
        XCTAssertEqual(gesture.handle(.up, at: 0.7), [.longRelease])
    }

    func testTripleClickProducesOneDoubleThenOneSingle() {
        var gesture = RemoteButtonGesture(allowsDoubleClick: true)
        _ = gesture.handle(.down, at: 0)
        _ = gesture.handle(.up, at: 0.05)
        _ = gesture.handle(.down, at: 0.1)
        XCTAssertEqual(gesture.handle(.up, at: 0.15), [.doubleClick])
        _ = gesture.handle(.down, at: 0.2)
        XCTAssertEqual(gesture.handle(.up, at: 0.25), [])
        XCTAssertEqual(gesture.handle(.timer, at: 0.56), [.singleClick])
    }

    func testPlayLongInputToggleAndDoublePasswordMappingsStayIndependent() throws {
        var config = AppConfig.fallback
        config.mappings["12:205=1.long"] = Action(type: "tvNetworkInputToggle")
        config.mappings["12:205=1.double"] = Action(type: "quickPassword")
        let decoded = try JSONDecoder().decode(AppConfig.self, from: JSONEncoder().encode(config))
        var gesture = RemoteButtonGesture(allowsDoubleClick: true)
        _ = gesture.handle(.down, at: 0)
        _ = gesture.handle(.up, at: 0.05)
        _ = gesture.handle(.down, at: 0.15)
        XCTAssertEqual(gesture.handle(.up, at: 0.2), [.doubleClick])
        XCTAssertEqual(decoded.mappings["12:205=1.double"]?.type, "quickPassword")
        _ = gesture.handle(.down, at: 1)
        XCTAssertEqual(gesture.handle(.timer, at: 1.56), [.longPress])
        XCTAssertEqual(gesture.handle(.timer, at: 3), [])
        XCTAssertEqual(gesture.handle(.up, at: 3.1), [.longRelease])
        XCTAssertEqual(decoded.mappings["12:205=1.long"]?.type, "tvNetworkInputToggle")
    }
}
