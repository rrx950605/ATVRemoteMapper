import XCTest
@testable import ATVRemoteMapper

final class CECVolumeTests: XCTestCase {
    func testAutomaticRouting() {
        XCTAssertFalse(VolumeControlMode.system.usesCEC(hdmiAudio: true))
        XCTAssertFalse(VolumeControlMode.automatic.usesCEC(hdmiAudio: false))
        XCTAssertTrue(VolumeControlMode.automatic.usesCEC(hdmiAudio: true))
        XCTAssertTrue(VolumeControlMode.hdmiCEC.usesCEC(hdmiAudio: false))
    }

    func testLegacyConfigDefaultsToSystem() throws {
        let data = Data(#"{"deviceNameContains":[],"mappings":{},"mouseStep":60,"wheelStep":4}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(AppConfig.self, from: data).effectiveVolumeControl, .system)
    }

    func testFramesAndExistingAddress() throws {
        XCTAssertEqual(try CECVolumeSender.sourceAddress(FakeCEC().configuration), 4)
        XCTAssertEqual(CECVolumeSender.frames(media: "volumeDown", source: 4), [[0x40, 0x44, 0x42], [0x40, 0x45]])
        XCTAssertEqual(CECVolumeSender.frames(media: "volumeUp", source: 8), [[0x80, 0x44, 0x41], [0x80, 0x45]])
        XCTAssertEqual(CECVolumeSender.standbyFrame(source: 4), [0x40, 0x36])
        XCTAssertEqual(CECVolumeSender.powerToggleFrames(source: 4), [[0x40, 0x44, 0x6b], [0x40, 0x45]])
        XCTAssertNil(CECVolumeSender.frames(media: "power", source: 4))
        XCTAssertNil(CECVolumeSender.standbyFrame(source: 0))
        XCTAssertNil(CECVolumeSender.powerToggleFrames(source: 0))
        XCTAssertNil(CECVolumeSender.frames(media: "volumeUp", source: 0))
    }

    func testDisabledOrAmbiguousAddressDoesNotWrite() {
        for mask: UInt16 in [0, 0x8011, 0x8110] {
            let fake = FakeCEC()
            fake.configuration[14] = UInt8(mask & 0xff)
            fake.configuration[15] = UInt8(mask >> 8)
            XCTAssertThrowsError(try sender(fake).send(media: "volumeDown"))
            XCTAssertTrue(fake.writes.isEmpty)
        }
        let fake = FakeCEC()
        fake.configuration[1] = 0
        XCTAssertThrowsError(try sender(fake).send(media: "volumeDown"))
        XCTAssertTrue(fake.writes.isEmpty)
    }

    func testAcknowledgedPressAndReleasePreserveTunnelSettings() throws {
        let fake = FakeCEC()
        XCTAssertTrue(try sender(fake).send(media: "volumeDown"))
        XCTAssertEqual(fake.writes.filter { $0.0 == 0x3020 }.map { $0.1 }, [[0x40, 0x44, 0x42], [0x40, 0x45]])
        XCTAssertTrue(fake.writes.allSatisfy { [0x3020, 0x3003, 0x3004].contains($0.0) })
    }

    func testStandbyTargetsTVWithoutKeyRelease() throws {
        let fake = FakeCEC()
        XCTAssertTrue(try sender(fake).sendStandby())
        XCTAssertEqual(fake.writes.filter { $0.0 == 0x3020 }.map { $0.1 }, [[0x40, 0x36]])
        XCTAssertTrue(fake.writes.allSatisfy { [0x3020, 0x3003, 0x3004].contains($0.0) })
    }

    func testPowerToggleTargetsTVWithKeyRelease() throws {
        let fake = FakeCEC()
        XCTAssertTrue(try sender(fake).sendPowerToggle())
        XCTAssertEqual(fake.writes.filter { $0.0 == 0x3020 }.map { $0.1 }, [[0x40, 0x44, 0x6b], [0x40, 0x45]])
    }

    func testInputToggleRoutesToHDMI2WithoutPretendingToBeItsSource() throws {
        let fake = FakeCEC()
        try sender(fake).sendInputSwitch(from: 1, to: 2, physicalAddress: 0x1000)
        XCTAssertEqual(fake.writes.filter { $0.0 == 0x3020 }.map { $0.1 }, [[0x4f, 0x80, 0x10, 0x00, 0x20, 0x00]])
        XCTAssertTrue(fake.writes.allSatisfy { [0x3020, 0x3003, 0x3004].contains($0.0) })
    }

    func testInputToggleActivatesMacOnlyWhenReturningToItsRealPort() throws {
        let fake = FakeCEC()
        try sender(fake).sendInputSwitch(from: 2, to: 1, physicalAddress: 0x1000)
        XCTAssertEqual(fake.writes.filter { $0.0 == 0x3020 }.map { $0.1 }, [
            [0x4f, 0x80, 0x20, 0x00, 0x10, 0x00], [0x40, 0x04], [0x4f, 0x82, 0x10, 0x00]])
        XCTAssertEqual(CECVolumeSender.inputSwitchFrames(source: 8, from: 1, to: 2, physicalAddress: 0x2000), [
            [0x8f, 0x80, 0x10, 0x00, 0x20, 0x00], [0x80, 0x04], [0x8f, 0x82, 0x20, 0x00]])
        for source: UInt8 in [0, 15, 255] {
            XCTAssertNil(CECVolumeSender.inputSwitchFrames(source: source, from: 1, to: 2, physicalAddress: 0x1000))
        }
    }

    func testInputToggleRejectsUnknownTopologyAndInvalidPorts() {
        for address: UInt16 in [0, 0x3000, 0x1100, 0xffff] {
            let fake = FakeCEC()
            XCTAssertThrowsError(try sender(fake).sendInputSwitch(from: 1, to: 2, physicalAddress: address))
            XCTAssertTrue(fake.writes.isEmpty)
        }
        XCTAssertNil(CECVolumeSender.inputSwitchFrames(source: 4, from: 1, to: 1, physicalAddress: 0x1000))
        XCTAssertNil(CECVolumeSender.inputSwitchFrames(source: 4, from: 0, to: 2, physicalAddress: 0x1000))
        XCTAssertNil(CECVolumeSender.inputSwitchFrames(source: 4, from: 1, to: 3, physicalAddress: 0x1000))
    }

    func testInputToggleDoesNotWriteWithDisabledOrAmbiguousAddress() {
        let disabled = FakeCEC()
        disabled.configuration[1] = 0
        let ambiguous = FakeCEC()
        ambiguous.configuration[14] = 0x30
        for fake in [disabled, ambiguous] {
            XCTAssertThrowsError(try sender(fake).sendInputSwitch(from: 1, to: 2, physicalAddress: 0x1000))
            XCTAssertTrue(fake.writes.isEmpty)
        }
    }

    func testInputToggleBusyChannelDoesNotOverwriteAnotherSender() {
        let fake = FakeCEC()
        fake.busy = true
        XCTAssertThrowsError(try sender(fake).sendInputSwitch(from: 1, to: 2, physicalAddress: 0x1000))
        XCTAssertTrue(fake.writes.isEmpty)
    }

    func testInputToggleRejectedRequestIsNotRetriedIndefinitely() {
        let fake = FakeCEC()
        fake.flags = 0x40
        XCTAssertThrowsError(try sender(fake).sendInputSwitch(from: 2, to: 1, physicalAddress: 0x1000))
        XCTAssertEqual(fake.writes.filter { $0.0 == 0x3020 }.map { $0.1 }, [[0x4f, 0x80, 0x20, 0x00, 0x10, 0x00]])
    }

    func testInputQueryUsesNewFeedbackWithoutClearingReceiveIRQ() throws {
        let fake = FakeCEC()
        fake.receivedFrames = [[], [0x8f, 0x82, 0x20, 0x00]]
        XCTAssertEqual(try sender(fake).queryActiveInput(), 2)
        XCTAssertEqual(fake.writes.filter { $0.0 == 0x3020 }.map { $0.1 }, [[0x4f, 0x85]])
        XCTAssertTrue(fake.writes.allSatisfy { [0x3020, 0x3003, 0x3004].contains($0.0) })
        XCTAssertTrue(fake.writes.filter { $0.0 == 0x3004 }.allSatisfy { $0.1 == [0xf0] })
    }

    func testInputQueryDoesNotTreatAStaleReceiveBufferAsNewFeedback() throws {
        let fake = FakeCEC()
        fake.receivedFrames = [[0x8f, 0x82, 0x20, 0x00]]
        XCTAssertNil(try sender(fake).queryActiveInput())
    }

    func testPowerCommandGateSuppressesDuplicateHIDReports() {
        var gate = CECPowerCommandGate(debounceInterval: 1)
        let start = Date(timeIntervalSinceReferenceDate: 100)
        XCTAssertTrue(gate.reserve(at: start))
        XCTAssertFalse(gate.reserve(at: start.addingTimeInterval(0.1)))
        gate.complete()
        XCTAssertFalse(gate.reserve(at: start.addingTimeInterval(0.9)))
        XCTAssertTrue(gate.reserve(at: start.addingTimeInterval(1)))
    }


    func testConsumedIRQIsNotClaimedAsAcknowledged() throws {
        let fake = FakeCEC()
        fake.flags = 0
        XCTAssertFalse(try sender(fake).send(media: "volumeDown"))
    }

    func testReleaseStillSentOnRejectedPress() {
        let fake = FakeCEC()
        fake.flags = 0x40
        XCTAssertThrowsError(try sender(fake).send(media: "volumeDown"))
        XCTAssertEqual(fake.writes.filter { $0.0 == 0x3020 }.map { $0.1 }.last, [0x40, 0x45])
    }

    func testBusyChannelDoesNotOverwriteAnotherSender() {
        let fake = FakeCEC()
        fake.busy = true
        XCTAssertThrowsError(try sender(fake).send(media: "volumeDown"))
        XCTAssertTrue(fake.writes.isEmpty)
        XCTAssertLessThan(fake.readCount, 130)
    }

    private func sender(_ fake: FakeCEC) -> CECVolumeSender {
        CECVolumeSender(registers: fake, sleep: { _ in })
    }
}

private final class FakeCEC: CECRegisterAccess {
    var configuration: [UInt8] = [7, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x10, 0x80]
    var writes: [(UInt32, [UInt8])] = []
    var flags: UInt8 = 0x10
    var busy = false
    var readCount = 0
    var receivedFrames: [[UInt8]] = []
    private var currentReceivedFrame: [UInt8] = []
    func read(_ address: UInt32, count: Int) throws -> [UInt8] {
        readCount += 1
        switch address {
        case 0x3000: return Array(configuration.prefix(count))
        case 0x3003: return [busy ? 0x80 : 0]
        case 0x3004: return [flags]
        case 0x3002:
            if !receivedFrames.isEmpty { currentReceivedFrame = receivedFrames.removeFirst() }
            return [currentReceivedFrame.isEmpty ? 0 : 0x80 | UInt8(currentReceivedFrame.count - 1)]
        case 0x3010: return Array(currentReceivedFrame.prefix(count))
        default: return [UInt8](repeating: 0, count: count)
        }
    }
    func write(_ address: UInt32, bytes: [UInt8]) throws { writes.append((address, bytes)) }
}
