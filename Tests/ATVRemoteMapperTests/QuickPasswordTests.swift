import AppKit
import Security
import XCTest
@testable import ATVRemoteMapper

final class QuickPasswordTests: XCTestCase {
    func testRejectsCommandsAndUnboundedInputButKeepsSpaces() throws {
        for input in ["", "x\ny", "x\ry", "x\ty", "x\0y", String(repeating: "x", count: 513)] {
            XCTAssertThrowsError(try QuickPasswordStore.validate(input))
        }
        XCTAssertNoThrow(try QuickPasswordStore.validate(" leading and trailing "))
        XCTAssertNoThrow(try QuickPasswordStore.validate(String(repeating: "x", count: 512)))
    }

    func testUnicodeInputRoundTripAndNoAutomaticSubmit() throws {
        let fixture = " Demo9!中🙂 "
        let events = try QuickPasswordEvents.make(fixture)
        let down = events.filter { $0.type == .keyDown }
        let actual = down.map { event -> String in
            var units = [UniChar](repeating: 0, count: 20)
            var length = 0
            event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
            return String(decoding: units.prefix(length), as: UTF16.self)
        }.joined()
        XCTAssertEqual(actual, fixture)
        XCTAssertEqual(events.filter { $0.type == .keyUp }.count, down.count)
        XCTAssertFalse(down.contains { $0.getIntegerValueField(.keyboardEventKeycode) == 0x24 })
        XCTAssertTrue(events.allSatisfy { !$0.flags.contains(.maskCommand) && !$0.flags.contains(.maskControl) })
        XCTAssertEqual(events.last?.flags, [])
    }

    func testASCIIHasPhysicalFallbackAndReleasesShift() throws {
        let events = try QuickPasswordEvents.make("Az9!")
        let down = events.filter { $0.type == .keyDown }
        XCTAssertEqual(down.map { $0.getIntegerValueField(.keyboardEventKeycode) }, [0x00, 0x06, 0x19, 0x12])
        XCTAssertTrue(down[0].flags.contains(.maskShift))
        XCTAssertFalse(down[1].flags.contains(.maskShift))
        XCTAssertTrue(down[3].flags.contains(.maskShift))
        XCTAssertEqual(events.last?.type, .flagsChanged)
        XCTAssertEqual(events.last?.flags, [])
    }

    func testNormalModeNeverTargetsChatOrLockScreen() {
        XCTAssertTrue(QuickPasswordTargetPolicy.allows(.passwordField, locked: false, secureField: true))
        XCTAssertFalse(QuickPasswordTargetPolicy.allows(.passwordField, locked: false, secureField: false))
        XCTAssertFalse(QuickPasswordTargetPolicy.allows(.passwordField, locked: true, secureField: true))
        XCTAssertTrue(QuickPasswordTargetPolicy.allows(.lockScreen, locked: true, secureField: false))
        XCTAssertFalse(QuickPasswordTargetPolicy.allows(.lockScreen, locked: false, secureField: true))
    }

    func testCombinedModeRoutesBothDestinationsButNeverAnOrdinaryTextField() {
        XCTAssertEqual(QuickPasswordTargetPolicy.target(.both, locked: false, secureField: true), .passwordField)
        XCTAssertEqual(QuickPasswordTargetPolicy.target(.both, locked: true, secureField: false), .lockScreen)
        XCTAssertEqual(QuickPasswordTargetPolicy.target(.both, locked: true, secureField: true), .lockScreen)
        XCTAssertNil(QuickPasswordTargetPolicy.target(.both, locked: false, secureField: false))
    }

    func testDestinationModesRoundTripAndLegacyModesStayAvailable() throws {
        for destination in QuickPasswordDestination.allCases {
            var config = AppConfig.fallback
            config.quickPasswordDestination = destination
            let decoded = try JSONDecoder().decode(AppConfig.self, from: JSONEncoder().encode(config))
            XCTAssertEqual(decoded.quickPasswordDestination, destination)
            XCTAssertFalse(destination.title.isEmpty)
        }
        XCTAssertEqual(QuickPasswordDestination(rawValue: "passwordField"), .passwordField)
        XCTAssertEqual(QuickPasswordDestination(rawValue: "lockScreen"), .lockScreen)
    }

    func testConfigurationContainsActionOnlyAndNoPassword() throws {
        var config = AppConfig.fallback
        config.mappings["12:205=1.double"] = Action(type: "quickPassword")
        config.quickPasswordDestination = .passwordField
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: data)
        XCTAssertEqual(decoded.mappings["12:205=1.double"]?.type, "quickPassword")
        XCTAssertEqual(decoded.quickPasswordDestination, .passwordField)
        XCTAssertNil(QuickPasswordStore.query[kSecValueData as String])
        XCTAssertEqual(QuickPasswordStore.query[kSecAttrSynchronizable as String] as? Bool, false)
    }
}
