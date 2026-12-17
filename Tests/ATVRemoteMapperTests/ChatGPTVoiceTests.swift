import CoreGraphics
import XCTest
@testable import ATVRemoteMapper

final class ChatGPTVoiceTests: XCTestCase {
    func testRemoteMicrophoneRoutingDoesNotDisableFnInOtherApps() {
        XCTAssertTrue(ChatGPTVoiceLauncher.usesRemoteMicOnly(foregroundBundleIdentifier: "com.openai.codex", doubleActionType: "chatGPTVoice"))
        XCTAssertFalse(ChatGPTVoiceLauncher.usesRemoteMicOnly(foregroundBundleIdentifier: "com.apple.TextEdit", doubleActionType: "chatGPTVoice"))
        XCTAssertFalse(ChatGPTVoiceLauncher.usesRemoteMicOnly(foregroundBundleIdentifier: "com.openai.codex", doubleActionType: "none"))
        XCTAssertFalse(ChatGPTVoiceLauncher.usesRemoteMicOnly(foregroundBundleIdentifier: nil, doubleActionType: "chatGPTVoice"))
    }
    func testShortcutIsControlShiftVAndReleasesModifiers() {
        let events = ChatGPTVoiceLauncher.shortcutEvents()
        let keyDown = events.filter { $0.type == .keyDown }
        XCTAssertEqual(keyDown.count, 1)
        XCTAssertEqual(keyDown.first?.getIntegerValueField(.keyboardEventKeycode), 0x09)
        XCTAssertEqual(keyDown.first?.flags, [.maskControl, .maskShift])
        XCTAssertEqual(events.last?.type, .flagsChanged)
        XCTAssertEqual(events.last?.flags, [])
    }

    func testSiriDoubleDoesNotEmitFnAndFollowingHoldStillWorks() {
        var gesture = RemoteButtonGesture(allowsDoubleClick: true)
        XCTAssertEqual(gesture.handle(.down, at: 0), [])
        XCTAssertEqual(gesture.handle(.up, at: 0.08), [])
        XCTAssertEqual(gesture.handle(.down, at: 0.18), [])
        XCTAssertEqual(gesture.handle(.up, at: 0.25), [.doubleClick])
        XCTAssertEqual(gesture.handle(.timer, at: 0.8), [])
        XCTAssertEqual(gesture.handle(.down, at: 1), [])
        XCTAssertEqual(gesture.handle(.timer, at: 1.6), [.longPress])
        XCTAssertEqual(gesture.handle(.up, at: 2), [.longRelease])
    }
}
