import Foundation
import XCTest
@testable import ATVRemoteMapper

final class CECHDMIAddressTests: XCTestCase {
    func testReadsHDMIVendorPhysicalPath() {
        for address: UInt16 in [0x1000, 0x2000, 0x1200] {
            XCTAssertEqual(CECHDMIAddress.physicalAddress(inEDID: edid([vendorBlock(address)])), address)
        }
    }

    func testDoesNotConfuseHDMIForumBlockWithPhysicalAddress() {
        XCTAssertNil(CECHDMIAddress.physicalAddress(inEDID: edid([[0x65, 0xd8, 0x5d, 0xc4, 0x10, 0x00]])))
        XCTAssertNil(CECHDMIAddress.physicalAddress(inEDID: edid([])))
        for address: UInt16 in [0, 0xffff] {
            XCTAssertNil(CECHDMIAddress.physicalAddress(inEDID: edid([vendorBlock(address)])))
        }
    }

    func testRejectsInvalidHeaderChecksumAndTruncation() {
        let valid = edid([vendorBlock(0x1000)])
        for index in [0, 20, 170] {
            var invalid = valid
            invalid[index] ^= 1
            XCTAssertNil(CECHDMIAddress.physicalAddress(inEDID: invalid))
        }
        XCTAssertNil(CECHDMIAddress.physicalAddress(inEDID: Data(valid.dropLast())))
        XCTAssertNil(CECHDMIAddress.physicalAddress(inEDID: Data()))
    }

    func testRejectsDataBlocksOutsideCollectionBounds() {
        XCTAssertNil(CECHDMIAddress.physicalAddress(inEDID: edid([[0x7f, 0x03, 0x0c, 0x00, 0x10, 0x00]])))
        var invalid = [UInt8](edid([vendorBlock(0x1000)]))
        invalid[130] = 3
        checksum(&invalid, start: 128)
        XCTAssertNil(CECHDMIAddress.physicalAddress(inEDID: Data(invalid)))
    }

    func testConflictingVendorPathsAreNotGuessed() {
        XCTAssertNil(CECHDMIAddress.physicalAddress(inEDID: edid([vendorBlock(0x1000) + vendorBlock(0x2000)])))
        XCTAssertEqual(CECHDMIAddress.physicalAddress(inEDID: edid([vendorBlock(0x1000) + vendorBlock(0x1000)])), 0x1000)
    }

    func testSearchesAllCTAExtensions() {
        XCTAssertEqual(CECHDMIAddress.physicalAddress(inEDID: edid([[], vendorBlock(0x1000)])), 0x1000)
    }

    private func vendorBlock(_ address: UInt16) -> [UInt8] {
        [0x65, 0x03, 0x0c, 0x00, UInt8(address >> 8), UInt8(address & 0xff)]
    }

    private func edid(_ collections: [[UInt8]]) -> Data {
        var bytes = [UInt8](repeating: 0, count: (collections.count + 1) * 128)
        bytes.replaceSubrange(0..<8, with: [0x00, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x00])
        bytes[126] = UInt8(collections.count)
        checksum(&bytes, start: 0)
        for (index, collection) in collections.enumerated() {
            let start = (index + 1) * 128
            bytes[start] = 0x02
            bytes[start + 1] = 0x03
            bytes[start + 2] = UInt8(4 + collection.count)
            bytes.replaceSubrange((start + 4)..<(start + 4 + collection.count), with: collection)
            checksum(&bytes, start: start)
        }
        return Data(bytes)
    }

    private func checksum(_ bytes: inout [UInt8], start: Int) {
        bytes[start + 127] = UInt8((256 - bytes[start..<(start + 127)].reduce(0, { $0 + Int($1) }) % 256) % 256)
    }
}
