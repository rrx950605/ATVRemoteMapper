import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError(message) }
}

@main
enum TextReassemblyTest {
    static func main() {
        let address = "02:00:00:00:00:01"
        let normalized = VoiceFrameParser.normalizeAddress(address)!
        let voice: [UInt8] = [0x0A, 0, 4, 0, 0x1B, 0x35, 0, 0, 0, 1, 0, 2, 0xB8, 0]
        func line(_ payload: [UInt8], boundary: UInt16 = 2, handle: UInt16 = 1,
                  address: String = "02:00:00:00:00:01") -> String {
            let header = handle | boundary << 12
            let bytes = [UInt8(header & 255), UInt8(header >> 8),
                         UInt8(payload.count & 255), UInt8(payload.count >> 8)] + payload
            return "Sep 05 00:00:00.000 \(address) 00:00:00:00:00:00 "
                + String(format: "0x%04X RECV ", handle)
                + bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
        }
        let parser = TextVoiceReassembler()
        expect(parser.ingest(line(voice))?.sequence == 1, "complete frame")
        for split in 4..<voice.count {
            expect(parser.ingest(line(Array(voice.prefix(split)))) == nil, "partial frame emitted")
            expect(parser.ingest(line(Array(voice.dropFirst(split)), boundary: 1))?.opusPayload == Data([0xB8, 0]),
                   "fragment split \(split)")
        }
        expect(parser.ingest(line(Array(voice.suffix(3)), boundary: 1)) == nil, "orphan continuation")
        expect(parser.ingest(line(Array(voice.prefix(6))), now: 1) == nil, "start fragment")
        expect(parser.ingest(line(Array(voice.dropFirst(6)), boundary: 1), now: 2) == nil, "expired assembly")
        expect(parser.ingest(line(Array(voice.prefix(6)))) == nil, "first connection")
        expect(parser.ingest(line(Array(voice.prefix(9)), handle: 7)) == nil, "second connection")
        expect(parser.ingest(line(Array(voice.dropFirst(6)), boundary: 1))?.connectionHandle == "0x0001", "interleaving 1")
        expect(parser.ingest(line(Array(voice.dropFirst(9)), boundary: 1, handle: 7))?.connectionHandle == "0x0007", "interleaving 7")
        expect(parser.ingest(line(voice + [0])) == nil, "overlong PDU")
        expect(parser.ingest(line(voice).replacingOccurrences(of: "RECV", with: "SEND")) == nil, "send")
        expect(parser.ingest(String(line(voice).dropLast(3))) == nil, "short ACL")
        expect(parser.ingest(line([255, 255, 4, 0])) == nil, "unbounded PDU")
        expect(parser.ingest(line(Array(voice.prefix(6)))) == nil, "interrupted start")
        expect(parser.ingest(line([0, 0, 5, 0])) == nil, "non-ATT interrupt")
        expect(parser.ingest(line(Array(voice.dropFirst(6)), boundary: 1)) == nil, "no stale assembly")
        expect(VoiceFrameParser.belongsToRemote(line(voice), address: normalized), "paired address")
        expect(!VoiceFrameParser.belongsToRemote(line(voice, address: "AA:BB:CC:DD:EE:FF"), address: normalized), "other address")
        print("Text ACL reassembly: PASS (complete, all fragment splits, expiry, interleaving, malformed, address filter)")
    }
}
