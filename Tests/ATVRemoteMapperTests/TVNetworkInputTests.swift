import Foundation
import XCTest
@testable import ATVRemoteMapper

final class TVNetworkInputTests: XCTestCase {
    private let config = TVNetworkConfiguration(address: "192.168.99.200:5555", expectedModel: "MiTV-MFFU0")

    func testOnlyExplicitLocalIPv4EndpointsAreAllowed() throws {
        XCTAssertEqual(try TVNetworkConfiguration(address: " 192.168.99.200 ").endpoint(), "192.168.99.200:5555")
        XCTAssertEqual(try TVNetworkConfiguration(address: "10.0.0.4:1234").endpoint(), "10.0.0.4:1234")
        XCTAssertEqual(try TVNetworkConfiguration(address: "172.16.0.8").endpoint(), "172.16.0.8:5555")
        for address in ["", "example.com", "8.8.8.8", "127.0.0.1", "192.168.1.256", "192.168.1.1; reboot",
                        "192.168.1.1:0", "192.168.1.1:65536", "192.168.1.1:", "192.168.1.1:5555:1", "172.32.1.2"] {
            XCTAssertThrowsError(try TVNetworkConfiguration(address: address).endpoint())
        }
    }

    func testReadsActiveSessionRatherThanTheInputInventory() {
        XCTAssertEqual(TVNetworkInputSwitcher.activeInput(fixture(1)), 1)
        XCTAssertEqual(TVNetworkInputSwitcher.activeInput(fixture(2)), 2)
        XCTAssertNil(TVNetworkInputSwitcher.activeInput("inputId: com.mediatek.tvinput/.hdmi.HDMIInputService/HW6"))
    }

    func testAmbiguousAndUnknownSessionsDoNotChooseAnInput() {
        let two = "sessionStateMap: ITvInputSession -> SessionState\n inputId: com.mediatek.tvinput/.hdmi.HDMIInputService/HW5\n inputId: com.mediatek.tvinput/.hdmi.HDMIInputService/HW6\n mCallbacks:"
        XCTAssertNil(TVNetworkInputSwitcher.activeInput(two))
        XCTAssertNil(TVNetworkInputSwitcher.activeInput(two.replacingOccurrences(of: "HW6", with: "HW7")))
        XCTAssertNil(TVNetworkInputSwitcher.activeInput("sessionStateMap:\n mCallbacks:\n inputId: com.mediatek.tvinput/.hdmi.HDMIInputService/HW6"))
    }

    func testSourceCommandsAreFixedAndLimitedToTwoPorts() throws {
        let first = try TVNetworkInputSwitcher.switchArguments(input: 1)
        XCTAssertEqual(Array(first.suffix(3)), ["--ei", "input", "23"])
        XCTAssertEqual(Array(try TVNetworkInputSwitcher.switchArguments(input: 2).suffix(3)), ["--ei", "input", "24"])
        XCTAssertTrue(first.contains("com.xiaomi.mitv.tvplayer/.ExternalSourceActivity"))
        XCTAssertThrowsError(try TVNetworkInputSwitcher.switchArguments(input: 3))
        XCTAssertThrowsError(try TVNetworkInputSwitcher.switchArguments(input: 0))
    }

    func testSwitchToHDMI2VerifiesTheRealSession() throws {
        let adb = FakeTVADB(dumps: [fixture(1), fixture(1), fixture(2)])
        let result = try TVNetworkInputSwitcher(adb: adb, sleep: { _ in }).toggle(config)
        XCTAssertEqual(result.from, 1)
        XCTAssertEqual(result.to, 2)
        XCTAssertEqual(adb.switches, [try TVNetworkInputSwitcher.switchArguments(input: 2)])
        XCTAssertEqual(adb.preparedEndpoint, "192.168.99.200:5555")
    }

    func testSwitchBackUsesCurrentStateNotRememberedRequests() throws {
        let adb = FakeTVADB(dumps: [fixture(2), fixture(1)])
        let result = try TVNetworkInputSwitcher(adb: adb, sleep: { _ in }).toggle(config)
        XCTAssertEqual(result.from, 2)
        XCTAssertEqual(result.to, 1)
        XCTAssertEqual(adb.switches, [try TVNetworkInputSwitcher.switchArguments(input: 1)])
    }

    func testMissingActualChangeIsNotReportedAsSuccess() {
        let adb = FakeTVADB(dumps: [fixture(1)])
        XCTAssertThrowsError(try TVNetworkInputSwitcher(adb: adb, sleep: { _ in }).toggle(config)) { error in
            guard case TVNetworkInputError.notConfirmed = error else { return XCTFail("Wrong error") }
        }
        XCTAssertEqual(adb.switches.count, 1)
    }

    func testWrongModelAndUnknownCurrentInputNeverSendSwitchCommands() {
        let wrongModel = FakeTVADB(dumps: [fixture(1)])
        wrongModel.model = "Different television"
        let unknownInput = FakeTVADB(dumps: ["sessionStateMap:\n mCallbacks:"])
        for adb in [wrongModel, unknownInput] {
            XCTAssertThrowsError(try TVNetworkInputSwitcher(adb: adb, sleep: { _ in }).toggle(config))
            XCTAssertTrue(adb.switches.isEmpty)
        }
    }

    func testActivityErrorsAreNotTreatedAsACompletedSwitch() {
        let adb = FakeTVADB(dumps: [fixture(1), fixture(2)])
        adb.activityResponse = "Error: Permission Denial"
        XCTAssertThrowsError(try TVNetworkInputSwitcher(adb: adb, sleep: { _ in }).toggle(config)) { error in
            guard case TVNetworkInputError.switchFailed = error else { return XCTFail("Wrong error") }
        }
    }

    func testCustomDesktopReturnsToMacHDMI1WithoutAnExistingInputSession() throws {
        let adb = FakeTVADB(dumps: ["sessionStateMap:\n mCallbacks:", fixture(1)])
        adb.activityDump = "topResumedActivity=ActivityRecord{abc u0 com.gathin.tvhome/.MainActivity t9}"
        let result = try TVNetworkInputSwitcher(adb: adb, sleep: { _ in }).toggle(config)
        XCTAssertEqual(result.from, 0)
        XCTAssertEqual(result.to, 1)
        XCTAssertEqual(adb.switches, [try TVNetworkInputSwitcher.switchArguments(input: 1)])
        XCTAssertEqual(TVNetworkInputSwitcher.transitionLabel(from: result.from, to: result.to), "电视桌面 → HDMI1")
    }

    func testResolvedHomeAlsoAllowsDesktopEntry() throws {
        let adb = FakeTVADB(dumps: ["sessionStateMap:\n mCallbacks:", fixture(1)])
        adb.activityDump = "topResumedActivity=ActivityRecord{abc u0 org.example.launcher/.Home t9}"
        adb.homeResolution = "priority=0\norg.example.launcher/org.example.launcher.Home\n"
        XCTAssertEqual(try TVNetworkInputSwitcher(adb: adb, sleep: { _ in }).toggle(config).to, 1)
    }

    func testForegroundDesktopTakesPriorityOverBackgroundHDMISession() throws {
        let adb = FakeTVADB(dumps: [fixture(1)])
        adb.activityDump = "topResumedActivity=ActivityRecord{abc u0 com.gathin.tvhome/.MainActivity t9}"
        let result = try TVNetworkInputSwitcher(adb: adb, sleep: { _ in }).toggle(config)
        XCTAssertEqual(result.from, 0)
        XCTAssertEqual(result.to, 1)
        XCTAssertEqual(adb.switches, [try TVNetworkInputSwitcher.switchArguments(input: 1)])
    }

    func testNonDesktopActivitiesStillDoNotTriggerFallback() {
        let adb = FakeTVADB(dumps: ["sessionStateMap:\n mCallbacks:"])
        adb.activityDump = "topResumedActivity=ActivityRecord{abc u0 com.xiaomi.mitv.settings/.MainActivity t9}"
        XCTAssertThrowsError(try TVNetworkInputSwitcher(adb: adb, sleep: { _ in }).toggle(config))
        XCTAssertTrue(adb.switches.isEmpty)
    }

    func testHomeDetectionRequiresTheActualForegroundActivity() {
        XCTAssertTrue(TVNetworkInputSwitcher.isHomeScreen("topResumedActivity=ActivityRecord{abc u0 com.mitv.tvhome/.MainActivityUserMode t9}"))
        XCTAssertTrue(TVNetworkInputSwitcher.isHomeScreen("mResumedActivity: ActivityRecord{abc u0 com.gathin.tvhome/com.gathin.tvhome.MainActivity t9}"))
        XCTAssertFalse(TVNetworkInputSwitcher.isHomeScreen("history=com.gathin.tvhome/.MainActivity\ntopResumedActivity=null"))
        XCTAssertFalse(TVNetworkInputSwitcher.isHomeScreen("topResumedActivity=ActivityRecord{abc u0 com.gathin.tvhome/.MainActivity t9}\ntopResumedActivity=ActivityRecord{def u0 org.example.video/.Player t10}"))
    }

    func testLegacyConfigStillDecodesWithoutTVNetworkSettings() throws {
        let data = Data(#"{"deviceNameContains":[],"mappings":{},"mouseStep":60,"wheelStep":4}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(AppConfig.self, from: data).tvNetwork)
        var value = AppConfig.fallback
        value.tvNetwork = config
        value.mappings["12:205=1.long"] = Action(type: "tvNetworkInputToggle")
        let decoded = try JSONDecoder().decode(AppConfig.self, from: JSONEncoder().encode(value))
        XCTAssertEqual(decoded.tvNetwork, config)
        XCTAssertEqual(decoded.mappings["12:205=1.long"]?.type, "tvNetworkInputToggle")
    }

    private func fixture(_ input: Int) -> String {
        """
        inputMap: inputId -> TvInputState
          inputId: com.mediatek.tvinput/.hdmi.HDMIInputService/HW6
        sessionStateMap: ITvInputSession -> SessionState
          session: SessionState
            inputId: com.mediatek.tvinput/.hdmi.HDMIInputService/HW\(input + 4)
        mCallbacks:
          inputId: com.mediatek.tvinput/.hdmi.HDMIInputService/HW6
        """
    }
}

private final class FakeTVADB: TVADBAccess {
    var model = "MiTV-MFFU0"
    var activityResponse = "Status: ok"
    var activityDump = ""
    var homeResolution = "com.mitv.tvhome/.MainActivityUserMode"
    var preparedEndpoint: String?
    var switches: [[String]] = []
    private var dumps: [String]

    init(dumps: [String]) { self.dumps = dumps }

    func prepare(endpoint: String) throws { preparedEndpoint = endpoint }

    func shell(_ arguments: [String], endpoint: String) throws -> String {
        if arguments == ["getprop", "ro.product.model"] { return model + "\n" }
        if arguments == ["dumpsys", "tv_input"] {
            let result = dumps.first ?? ""
            if dumps.count > 1 { dumps.removeFirst() }
            return result
        }
        if arguments == ["dumpsys", "activity", "activities"] { return activityDump }
        if arguments.first == "cmd" { return homeResolution }
        switches.append(arguments)
        return activityResponse
    }
}
