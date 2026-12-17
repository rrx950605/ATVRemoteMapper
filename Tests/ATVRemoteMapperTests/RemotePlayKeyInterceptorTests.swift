import AppKit
import XCTest
@testable import ATVRemoteMapper

final class RemotePlayKeyInterceptorTests: XCTestCase {
    func testCaptureIsLimitedToKnownAppleRemoteConsumerButtons() {
        for productID in [614, 621, 788, 789] {
            XCTAssertTrue(RemoteConsumerCapturePolicy.shouldCapture(vendorID: 76, productID: productID, usagePage: 12, usage: 1))
        }
        XCTAssertFalse(RemoteConsumerCapturePolicy.shouldCapture(vendorID: 0x5AC, productID: 789, usagePage: 12, usage: 1))
        XCTAssertFalse(RemoteConsumerCapturePolicy.shouldCapture(vendorID: 76, productID: 123, usagePage: 12, usage: 1))
    }

    func testCaptureExcludesTouchAudioSensorsAndRealKeyboards() {
        for pair in [(13, 1), (13, 5), (12, 4), (12, 265), (32, 224), (32, 66), (65280, 11), (1, 6), (1, 2)] {
            XCTAssertFalse(RemoteConsumerCapturePolicy.shouldCapture(vendorID: 76, productID: 789, usagePage: pair.0, usage: pair.1))
        }
    }

    func testUnrelatedKeyboardPlayIsNotSuppressed() {
        var filter = RemotePlayKeySuppression()
        XCTAssertFalse(filter.contains(1))
        filter.record(down: true, at: 2)
        filter.record(down: false, at: 3)
        XCTAssertFalse(filter.contains(1.8))
        XCTAssertFalse(filter.contains(3.2))
    }

    func testDownRepeatAndUpAreSuppressedThroughoutHold() {
        var filter = RemotePlayKeySuppression()
        filter.record(down: true, at: 1)
        XCTAssertTrue(filter.contains(1))
        XCTAssertTrue(filter.contains(2.5))
        filter.record(down: false, at: 4)
        XCTAssertTrue(filter.contains(4))
        XCTAssertFalse(filter.contains(4.1))
    }

    func testTapCanArriveJustBeforeHIDCallback() {
        var filter = RemotePlayKeySuppression()
        filter.record(down: true, at: 1.01)
        XCTAssertTrue(filter.contains(1))
        XCTAssertFalse(filter.contains(0.8))
    }

    func testDoubleClickKeepsBothPressIntervals() {
        var filter = RemotePlayKeySuppression()
        filter.record(down: true, at: 1)
        filter.record(down: false, at: 1.05)
        filter.record(down: true, at: 1.2)
        filter.record(down: false, at: 1.25)
        for timestamp in [1.0, 1.05, 1.2, 1.25] { XCTAssertTrue(filter.contains(timestamp)) }
        XCTAssertFalse(filter.contains(1.5))
    }

    func testDisconnectAndMissingReleaseDoNotBlockKeyboardIndefinitely() {
        var filter = RemotePlayKeySuppression()
        filter.record(down: true, at: 1)
        filter.cancel(at: 2)
        XCTAssertTrue(filter.contains(2))
        XCTAssertFalse(filter.contains(2.2))
        filter.record(down: true, at: 3)
        XCTAssertFalse(filter.contains(34))
    }

    func testDuplicateDownDoesNotRestartBoundedHold() {
        var filter = RemotePlayKeySuppression()
        filter.record(down: true, at: 1)
        filter.record(down: true, at: 20)
        XCTAssertFalse(filter.contains(32))
    }

    func testOnlyNativePlayDownUpAndRepeatAreCandidates() throws {
        for state in [0xA00, 0xA01, 0xB00] {
            XCTAssertTrue(RemotePlayKeyInterceptor.isNativePlayEvent(try event(key: 16, flags: state)))
        }
        for key in [0, 1, 7, 17, 18, 19, 20] {
            XCTAssertFalse(RemotePlayKeyInterceptor.isNativePlayEvent(try event(key: key, flags: 0xA00)))
        }
        XCTAssertFalse(RemotePlayKeyInterceptor.isNativePlayEvent(try event(key: 16, flags: 0)))
        XCTAssertFalse(RemotePlayKeyInterceptor.isNativePlayEvent(try event(key: 16, flags: 0xA00, subtype: 9)))
    }

    func testSingleClickHasOneDownUpAndBypassesItsOwnTap() throws {
        let events = RemotePlayKeyInterceptor.singleClickEvents()
        XCTAssertEqual(events.count, 2)
        for (index, event) in events.enumerated() {
            XCTAssertEqual(event.getIntegerValueField(.eventSourceUserData), RemotePlayKeyInterceptor.syntheticMarker)
            XCTAssertFalse(RemotePlayKeyInterceptor.isNativePlayEvent(event))
            let native = try XCTUnwrap(NSEvent(cgEvent: event))
            XCTAssertEqual(native.data1 >> 16, 16)
            XCTAssertEqual((native.data1 >> 8) & 0xFF, index == 0 ? 0xA : 0xB)
        }
    }

    private func event(key: Int, flags: Int, subtype: Int16 = 8) throws -> CGEvent {
        try XCTUnwrap(NSEvent.otherEvent(
            with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, subtype: subtype,
            data1: (key << 16) | flags, data2: -1
        )?.cgEvent)
    }
}
