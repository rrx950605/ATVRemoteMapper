import XCTest
@testable import ATVRemoteMapper

final class CECInputToggleTests: XCTestCase {
    func testFallbackAlternatesOnlyAfterARequestWasSent() {
        var state = CECInputToggleState()
        XCTAssertEqual(state.transition(reportedInput: nil, connectedInput: 1).to, 2)
        XCTAssertNil(state.lastRequestedInput)
        state.didRequest(2)
        XCTAssertEqual(state.transition(reportedInput: nil, connectedInput: 1).to, 1)
        state.didRequest(1)
        XCTAssertEqual(state.transition(reportedInput: nil, connectedInput: 1).to, 2)
    }

    func testFreshFeedbackOverridesLastRequestedInput() {
        let state = CECInputToggleState(lastRequestedInput: 1)
        XCTAssertEqual(state.transition(reportedInput: 2, connectedInput: 1).from, 2)
        XCTAssertEqual(state.transition(reportedInput: 2, connectedInput: 1).to, 1)
    }

    func testFallbackSurvivesServiceRestartAndRejectsInvalidStoredPorts() {
        XCTAssertEqual(CECInputToggleState(lastRequestedInput: 2).transition(reportedInput: nil, connectedInput: 1).to, 1)
        XCTAssertEqual(CECInputToggleState(lastRequestedInput: 8).transition(reportedInput: 9, connectedInput: 2).to, 1)
        var state = CECInputToggleState(lastRequestedInput: 1)
        state.didRequest(3)
        XCTAssertEqual(state.lastRequestedInput, 1)
    }

    func testParsesTVRoutingAndExternalActiveSourceFeedback() {
        for frame: [UInt8] in [[0x0f, 0x80, 0x10, 0x00, 0x20, 0x00],
                              [0x0f, 0x81, 0x20, 0x00], [0x0f, 0x86, 0x20, 0x00],
                              [0x8f, 0x82, 0x20, 0x00], [0x8f, 0x82, 0x21, 0x00]] {
            XCTAssertEqual(CECVolumeSender.reportedInput(frame, ownSource: 4), 2)
        }
        XCTAssertEqual(CECVolumeSender.reportedInput([0x0f, 0x86, 0x10, 0x00], ownSource: 4), 1)
    }

    func testIgnoresMalformedNonBroadcastOwnAndUntrustedRoutingFrames() {
        for frame: [UInt8] in [[], [0x0f], [0x0f, 0x81], [0x0f, 0x86], [0x0f, 0x80, 0x10],
                              [0x4f, 0x82, 0x10, 0x00], [0x80, 0x82, 0x20, 0x00],
                              [0x8f, 0x86, 0x20, 0x00], [0x0f, 0x81, 0x30, 0x00],
                              [0x0f, 0x83, 0x20, 0x00], [0x0f, 0x82, 0x20, 0x00]] {
            XCTAssertNil(CECVolumeSender.reportedInput(frame, ownSource: 4))
        }
    }
}
