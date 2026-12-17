import Darwin
import Foundation

@main
enum TailRouterTest {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else { exit(2) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("atv-tail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        guard let encoder = test_remote_encoder() else { fatalError("encoder") }
        defer { opus_encoder_destroy(encoder) }
        var pcm = [Int16](repeating: 0, count: 960)
        var packet = [UInt8](repeating: 0, count: 255)
        func acl(_ payload: [UInt8], boundary: UInt8) -> String {
            let raw = [UInt8(1), boundary << 4, UInt8(payload.count), UInt8(0)] + payload
            return "Sep 05 00:00:00.000 02:00:00:00:00:01 0x0001 RECV "
                + raw.map { String(format: "%02X", $0) }.joined(separator: " ") + "\n"
        }
        var lines = ""
        for sequence in 0..<50 {
            for i in pcm.indices {
                pcm[i] = Int16(9000 * sin(2 * Double.pi * 440 * Double(i + sequence * 960) / 48000))
            }
            let length = opus_encode(encoder, &pcm, 960, &packet, 255)
            guard length > 0, length <= 255, packet[0] == 0xB8 else { fatalError("unexpected test Opus format") }
            let opus = Array(packet.prefix(Int(length)))
            let att = [UInt8(0x1B), 0x35, 0, 0, 0, UInt8(sequence), 0, UInt8(opus.count)] + opus
            let pdu = [UInt8(att.count), 0, 4, 0] + att
            let split = pdu.count / 2
            lines += acl(Array(pdu.prefix(split)), boundary: 2)
            lines += acl(Array(pdu.dropFirst(split)), boundary: 1)
        }
        let capture = directory.appendingPathComponent("capture")
        try Data().write(to: capture)
        let writer = try FileHandle(forWritingTo: capture)
        let reader = try FileHandle(forReadingFrom: capture)
        try FileManager.default.removeItem(at: capture)
        defer { try? writer.close(); try? reader.close() }
        let wav = directory.appendingPathComponent("system.wav")
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
        process.arguments = ["--tail-stdin", "--remote-address", "020000000001", "--no-ring",
                             "--wav", wav.path, "--expect-frames", "50"]
        process.standardInput = reader
        process.standardOutput = output
        process.standardError = output
        try process.run()
        usleep(100000)
        // Deliberately cross line and ACL boundaries, including periods at temporary EOF.
        let bytes = Array(lines.utf8)
        var offset = 0
        while offset < bytes.count {
            let end = min(offset + 137, bytes.count)
            try writer.write(contentsOf: bytes[offset..<end])
            offset = end
            usleep(1000)
        }
        usleep(500000)
        process.terminate()
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline { usleep(10000) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
        let result = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        print(result)
        guard process.terminationStatus == 0, result.contains("decoded=50 bad=0"),
              result.contains("plc=0"), result.contains("samples=48000"),
              (try Data(contentsOf: wav)).count == 96044 else { fatalError("tail integration failed") }
        print("Unlinked-file tail -> ACL reassembly -> Opus -> 48 kHz WAV: PASS")
    }
}
