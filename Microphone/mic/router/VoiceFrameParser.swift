//
//  VoiceFrameParser.swift
//
//  Parser for PacketLogger's `convert -s -f nhdr` line format. The connection handle is
//  intentionally not hard-coded: it changes after Bluetooth reconnects.
//
import Foundation

struct RemoteVoiceFrame {
    let connectionHandle: String
    let attributeHandle: UInt16
    let sequence: UInt16
    let opusPayload: Data
}

/// Live PacketLogger emits ACL fragments; offline conversion has already joined them.
final class TextVoiceReassembler {
    private struct Pending {
        let length: Int
        var bytes: [UInt8]
        let started: TimeInterval
    }
    private var pending: [UInt16: Pending] = [:]

    func ingest(_ line: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> RemoteVoiceFrame? {
        let fields = line.split(whereSeparator: { $0.isWhitespace })
        guard let direction = fields.firstIndex(of: "RECV"), direction > 0,
              fields[direction - 1].hasPrefix("0x"), direction + 1 < fields.count else { return nil }
        var bytes: [UInt8] = []
        for field in fields[(direction + 1)...] {
            guard field.count == 2, let byte = UInt8(field, radix: 16) else { return nil }
            bytes.append(byte)
        }
        guard bytes.count >= 4 else { return nil }
        let header = UInt16(bytes[0]) | UInt16(bytes[1]) << 8
        let handle = header & 0x0FFF
        let boundary = (header >> 12) & 3
        let aclLength = Int(bytes[2]) | Int(bytes[3]) << 8
        pending = pending.filter { now - $0.value.started < 0.5 }
        guard aclLength == bytes.count - 4, aclLength > 0 else {
            pending[handle] = nil
            return nil
        }
        let payload = Array(bytes.dropFirst(4))
        if boundary == 0 || boundary == 2 {
            pending[handle] = nil
            guard payload.count >= 4 else { return nil }
            let length = Int(payload[0]) | Int(payload[1]) << 8
            guard length >= 8, length <= 512, payload[2] == 4, payload[3] == 0 else { return nil }
            pending[handle] = Pending(length: length + 4, bytes: payload, started: now)
        } else if boundary == 1 {
            guard pending[handle] != nil else { return nil }
            pending[handle]!.bytes.append(contentsOf: payload)
        } else {
            pending[handle] = nil
            return nil
        }
        guard let pdu = pending[handle] else { return nil }
        guard pdu.bytes.count >= pdu.length else { return nil }
        pending[handle] = nil
        guard pdu.bytes.count == pdu.length, pdu.bytes[4] == 0x1B else { return nil }
        return VoiceFrameParser.parse(bytes: pdu.bytes, handle: String(format: "0x%04X", handle))
    }
}

enum VoiceFrameParser {
    static func normalizeAddress(_ text: String) -> String? {
        let value = text.uppercased().filter { !":-[]()".contains($0) }
        return value.count == 12 && value.allSatisfy({ $0.isHexDigit }) ? value : nil
    }

    static func belongsToRemote(_ line: String, address: String) -> Bool {
        let fields = line.split(whereSeparator: { $0.isWhitespace })
        guard let direction = fields.firstIndex(of: "RECV"), direction > 1 else { return false }
        return fields[..<(direction - 1)].contains {
            normalizeAddress(String($0)) == address
        }
    }

    private static let notificationSignature: [UInt8] = [0x04, 0x00, 0x1B]
    static func parse(_ line: String) -> RemoteVoiceFrame? {
        let fields = line.split(whereSeparator: { $0.isWhitespace })
        guard let directionIndex = fields.firstIndex(of: "RECV"),
              directionIndex >= 1,
              directionIndex + 1 < fields.count else {
            return nil
        }

        let handle = String(fields[directionIndex - 1])
        guard handle.hasPrefix("0x"), handle.count == 6 else { return nil }

        var bytes: [UInt8] = []
        bytes.reserveCapacity(fields.count - directionIndex - 1)
        for field in fields[(directionIndex + 1)...] {
            guard field.count == 2, let byte = UInt8(field, radix: 16) else { return nil }
            bytes.append(byte)
        }

        return parse(bytes: bytes, handle: handle)
    }

    /// Core extractor shared by the text path and the binary `.pklg` path. `bytes` must be a
    /// buffer that contains the ATT notification signature `04 00 1B` and a notification value
    /// matching the remote's exact sequence/length/Opus framing. ATT value handles are allocated
    /// by each remote's GATT layout, so they must be retained as metadata rather than whitelisted.
    /// For the text path this is the whole
    /// raw ACL packet; for the binary path it is the reassembled L2CAP PDU. The logic beyond the
    /// signature — sequence, Opus length, TOC 0xB8 — is identical, so both paths decode the same
    /// frames (verified: cap_mic.pklg → 804 frames, byte-for-byte with the text capture).
    static func parse(bytes: [UInt8], handle: String) -> RemoteVoiceFrame? {
        guard let signatureIndex = firstIndex(of: notificationSignature, in: bytes),
              signatureIndex + notificationSignature.count + 2 <= bytes.count else { return nil }
        let attributeIndex = signatureIndex + notificationSignature.count
        let attributeHandle = UInt16(bytes[attributeIndex])
            | (UInt16(bytes[attributeIndex + 1]) << 8)
        let valueIndex = attributeIndex + 2
        guard valueIndex + 5 <= bytes.count else { return nil }

        let sequence = UInt16(bytes[valueIndex + 2])
            | (UInt16(bytes[valueIndex + 3]) << 8)
        let opusLength = Int(bytes[valueIndex + 4])
        let opusIndex = valueIndex + 5
        guard opusLength >= 2, opusIndex + opusLength <= bytes.count else { return nil }

        let payload = Array(bytes[opusIndex..<(opusIndex + opusLength)])
        guard payload.first == 0xB8 else { return nil }
        return RemoteVoiceFrame(connectionHandle: handle,
                                attributeHandle: attributeHandle,
                                sequence: sequence,
                                opusPayload: Data(payload))
    }

    private static func firstIndex(of needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
        for start in 0...(haystack.count - needle.count) {
            if haystack[start..<(start + needle.count)].elementsEqual(needle) {
                return start
            }
        }
        return nil
    }
}
