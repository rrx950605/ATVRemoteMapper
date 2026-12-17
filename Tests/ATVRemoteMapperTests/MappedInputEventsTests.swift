import CoreGraphics
import XCTest
@testable import ATVRemoteMapper

final class MappedInputEventsTests: XCTestCase {
    func testPasteAndCloseReleaseCommandAfterShortcutKeyUp() {
        for code: CGKeyCode in [0x09, 0x0d] {
            let events = MappedInputEvents.keyPress(code, modifiers: .maskCommand)
            XCTAssertEqual(events.map(\.type), [.flagsChanged, .keyDown, .keyUp, .flagsChanged])
            XCTAssertEqual(events.map { $0.getIntegerValueField(.keyboardEventKeycode) }, [0x37, Int64(code), Int64(code), 0x37])
            XCTAssertEqual(events.map(\.flags), [.maskCommand, .maskCommand, .maskCommand, []])
        }
    }

    func testMultipleModifiersReleaseInReverseOrder() {
        let events = MappedInputEvents.keyPress(0x0d, modifiers: [.maskCommand, .maskShift])
        XCTAssertEqual(events.count, 6)
        XCTAssertEqual(events.map(\.flags), [.maskShift, [.maskShift, .maskCommand],
            [.maskShift, .maskCommand], [.maskShift, .maskCommand], .maskShift, []])
        XCTAssertEqual(events.suffix(2).map { $0.getIntegerValueField(.keyboardEventKeycode) }, [0x37, 0x38])
    }

    func testMouseActionsAreUnmodifiedSingleClicksAtOnePosition() {
        let point = CGPoint(x: 340, y: 520)
        for button in [CGMouseButton.left, .right, CGMouseButton(rawValue: 3)!] {
            let events = MappedInputEvents.mouseClick(at: point, button: button)
            XCTAssertEqual(events.count, 2)
            for event in events {
                XCTAssertEqual(event.flags, [])
                XCTAssertEqual(event.location, point)
                XCTAssertEqual(event.getIntegerValueField(.mouseEventClickState), 1)
                XCTAssertEqual(event.getIntegerValueField(.mouseEventButtonNumber), Int64(button.rawValue))
            }
            XCTAssertEqual(events.last?.getDoubleValueField(.mouseEventPressure), 0)
        }
    }

    func testConfirmGestureActionsDoNotLeakModifiersIntoFollowingClick() {
        let paste = MappedInputEvents.keyPress(0x09, modifiers: .maskCommand)
        let enter = MappedInputEvents.keyPress(0x24)
        let click = MappedInputEvents.mouseClick(at: .zero, button: .left)
        XCTAssertEqual(paste.last?.flags, [])
        XCTAssertEqual(enter.map(\.flags), [[], []])
        XCTAssertEqual(click.map(\.flags), [[], []])
        XCTAssertEqual(click.map(\.type), [.leftMouseDown, .leftMouseUp])
    }
}
