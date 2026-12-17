import CoreAudio
import CoreFoundation
import Darwin
import Foundation
import IOKit

enum VolumeControlMode: String {
    case system, automatic, hdmiCEC

    func usesCEC(hdmiAudio: Bool) -> Bool {
        self == .hdmiCEC || (self == .automatic && hdmiAudio)
    }
}

enum CECError: Error, CustomStringConvertible {
    case unavailable, ambiguous, disabled, addressUnavailable, busy, timeout
    case physicalAddressUnavailable, unsupportedInputRoute
    case io(IOReturn), rejected(UInt8)

    var description: String {
        switch self {
        case .unavailable: return "未发现可用的 HDMI-CEC 通道"
        case .ambiguous: return "检测到多个 CEC 通道，未发送以避免控制错误的电视"
        case .disabled: return "CEC 通道未启用，请检查电视 HDMI-CEC 设置"
        case .addressUnavailable: return "macOS 尚未分配唯一的 CEC 逻辑地址"
        case .physicalAddressUnavailable: return "无法确认 HDMI 端口地址，未发送信号源切换。"
        case .unsupportedInputRoute: return "仅支持直连电视的 HDMI1 / HDMI2 切换，未发送无效路由。"
        case .busy: return "CEC 通道正忙"
        case .timeout: return "CEC 发送超时"
        case .io(let code): return String(format: "CEC 接口错误 0x%08x", code)
        case .rejected(let flags): return String(format: "电视未确认 CEC 指令 (0x%02x)", flags)
        }
    }
}

protocol CECRegisterAccess {
    func read(_ address: UInt32, count: Int) throws -> [UInt8]
    func write(_ address: UInt32, bytes: [UInt8]) throws
}

enum CECHDMIAddress {
    static func directInput(_ address: UInt16) -> Int? {
        guard address == 0x1000 || address == 0x2000 else { return nil }
        return Int(address >> 12)
    }

    static func physicalAddress(inEDID data: Data) -> UInt16? {
        let bytes = [UInt8](data)
        guard bytes.count >= 128,
              Array(bytes.prefix(8)) == [0x00, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x00],
              bytes.prefix(128).reduce(0, { $0 + Int($1) }) & 0xff == 0 else { return nil }
        let extensionCount = Int(bytes[126])
        guard bytes.count >= (extensionCount + 1) * 128 else { return nil }
        var addresses = Set<UInt16>()
        for block in 0..<extensionCount {
            let start = (block + 1) * 128
            let end = start + 128
            guard bytes[start] == 0x02 else { continue }
            guard bytes[start..<end].reduce(0, { $0 + Int($1) }) & 0xff == 0 else { return nil }
            let collectionEnd = Int(bytes[start + 2])
            if collectionEnd == 0 { continue }
            guard (4...127).contains(collectionEnd) else { return nil }
            var offset = start + 4
            while offset < start + collectionEnd {
                let header = bytes[offset]
                let length = Int(header & 0x1f)
                let payload = offset + 1
                guard payload + length <= start + collectionEnd else { return nil }
                // HDMI VSDB uses little-endian OUI 0x000c03 and a big-endian path.
                if header >> 5 == 3, length >= 5,
                   Array(bytes[payload..<(payload + 3)]) == [0x03, 0x0c, 0x00] {
                    addresses.insert(UInt16(bytes[payload + 3]) << 8 | UInt16(bytes[payload + 4]))
                }
                offset = payload + length
            }
        }
        guard addresses.count == 1, let address = addresses.first,
              address != 0, address != 0xffff else { return nil }
        return address
    }

    static func currentPhysicalAddress() throws -> UInt16 {
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault,
            IOServiceMatching("IOPortTransportStateDisplayPort"), &iterator)
        guard result == KERN_SUCCESS else { throw CECError.io(result) }
        defer { IOObjectRelease(iterator) }
        var addresses: [UInt16] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(parent) }
            var name = [CChar](repeating: 0, count: 128)
            guard IORegistryEntryGetName(parent, &name) == KERN_SUCCESS,
                  String(cString: name) == "Port-HDMI",
                  let data = IORegistryEntryCreateCFProperty(entry, "EDID" as CFString, nil, 0)?.takeRetainedValue() as? Data,
                  let address = physicalAddress(inEDID: data) else { continue }
            addresses.append(address)
        }
        guard addresses.count == 1 else { throw CECError.physicalAddressUnavailable }
        return addresses[0]
    }
}

struct CECInputToggleState {
    private(set) var lastRequestedInput: Int?

    init(lastRequestedInput: Int? = nil) {
        self.lastRequestedInput = lastRequestedInput.flatMap { (1...2).contains($0) ? $0 : nil }
    }

    func transition(reportedInput: Int?, connectedInput: Int) -> (from: Int, to: Int) {
        let reported = reportedInput.flatMap { (1...2).contains($0) ? $0 : nil }
        let current = reported ?? lastRequestedInput ?? connectedInput
        return (current, current == 1 ? 2 : 1)
    }

    mutating func didRequest(_ input: Int) {
        if (1...2).contains(input) { lastRequestedInput = input }
    }
}

struct CECPowerCommandGate {
    let debounceInterval: TimeInterval
    private(set) var isInFlight = false
    private var nextAllowedAt = Date.distantPast

    init(debounceInterval: TimeInterval = 1) {
        self.debounceInterval = debounceInterval
    }

    mutating func reserve(at now: Date) -> Bool {
        guard !isInFlight, now >= nextAllowedAt else { return false }
        isInFlight = true
        nextAllowedAt = now.addingTimeInterval(debounceInterval)
        return true
    }

    mutating func complete() {
        isInFlight = false
    }
}

// These IOKit exports have no public SDK headers. Resolve them optionally so
// unsupported macOS versions still launch with normal system volume controls.
final class DPCDConnection: CECRegisterAccess {
    typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    typealias Read = @convention(c) (CFTypeRef, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    typealias Write = @convention(c) (CFTypeRef, UInt32, UnsafeRawPointer, UInt32) -> IOReturn

    private static let library = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
    private let device: CFTypeRef
    private let readFunction: Read
    private let writeFunction: Write

    private init(device: CFTypeRef, read: @escaping Read, write: @escaping Write) {
        self.device = device
        readFunction = read
        writeFunction = write
    }

    static func openSingle() throws -> DPCDConnection {
        guard let library,
              let createSymbol = dlsym(library, "IODPDeviceCreateWithService"),
              let readSymbol = dlsym(library, "IODPDeviceReadDPCD"),
              let writeSymbol = dlsym(library, "IODPDeviceWriteDPCD") else { throw CECError.unavailable }
        let create = unsafeBitCast(createSymbol, to: Create.self)
        let read = unsafeBitCast(readSymbol, to: Read.self)
        let write = unsafeBitCast(writeSymbol, to: Write.self)
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPDPDeviceProxy"), &iterator)
        guard result == KERN_SUCCESS else { throw CECError.io(result) }
        defer { IOObjectRelease(iterator) }
        var candidates: [DPCDConnection] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            let location = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, nil, 0)?.takeRetainedValue() as? String
            guard location == "External", let device = create(nil, entry)?.takeRetainedValue() else { continue }
            let connection = DPCDConnection(device: device, read: read, write: write)
            if let capability = try? connection.read(0x3000, count: 1).first, capability & 1 != 0 {
                candidates.append(connection)
            }
        }
        guard !candidates.isEmpty else { throw CECError.unavailable }
        guard candidates.count == 1 else { throw CECError.ambiguous }
        return candidates[0]
    }

    func read(_ address: UInt32, count: Int) throws -> [UInt8] {
        precondition((1...16).contains(count))
        var bytes = [UInt8](repeating: 0, count: count)
        let result = bytes.withUnsafeMutableBytes { readFunction(device, address, $0.baseAddress!, UInt32(count)) }
        guard result == KERN_SUCCESS else { throw CECError.io(result) }
        return bytes
    }

    func write(_ address: UInt32, bytes: [UInt8]) throws {
        precondition((1...16).contains(bytes.count))
        // Never alter tunnel enable, snooping, address masks, link or power state.
        precondition(address == 0x3020 || address == 0x3003 || address == 0x3004)
        let result = bytes.withUnsafeBytes { writeFunction(device, address, $0.baseAddress!, UInt32(bytes.count)) }
        guard result == KERN_SUCCESS else { throw CECError.io(result) }
    }
}

struct CECVolumeSender {
    let registers: CECRegisterAccess
    var sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }

    static func sourceAddress(_ registers: [UInt8]) throws -> UInt8 {
        guard registers.count == 16, registers[0] & 1 != 0 else { throw CECError.unavailable }
        guard registers[1] & 1 != 0 else { throw CECError.disabled }
        let mask = (UInt16(registers[14]) | UInt16(registers[15]) << 8) & 0x7fff
        let addresses = (1...14).filter { mask & (1 << $0) != 0 }
        guard addresses.count == 1, mask & 1 == 0 else { throw CECError.addressUnavailable }
        return UInt8(addresses[0])
    }

    static func frames(media: String, source: UInt8) -> [[UInt8]]? {
        let codes: [String: UInt8] = ["volumeUp": 0x41, "volumeDown": 0x42, "mute": 0x43]
        guard let code = codes[media], (1...14).contains(source) else { return nil }
        return [[source << 4, 0x44, code], [source << 4, 0x45]]
    }

    static func standbyFrame(source: UInt8) -> [UInt8]? {
        guard (1...14).contains(source) else { return nil }
        return [source << 4, 0x36]
    }

    static func powerToggleFrames(source: UInt8) -> [[UInt8]]? {
        guard (1...14).contains(source) else { return nil }
        return [[source << 4, 0x44, 0x6b], [source << 4, 0x45]]
    }

    static func inputSwitchFrames(source: UInt8, from: Int, to: Int, physicalAddress: UInt16) -> [[UInt8]]? {
        guard (1...14).contains(source), (1...2).contains(from), (1...2).contains(to), from != to,
              let connectedInput = CECHDMIAddress.directInput(physicalAddress) else { return nil }
        // Request a routing change without impersonating the TV or HDMI2's source.
        var frames: [[UInt8]] = [[source << 4 | 0x0f, 0x80, UInt8(from << 4), 0x00, UInt8(to << 4), 0x00]]
        if to == connectedInput {
            frames.append([source << 4, 0x04])
            frames.append([source << 4 | 0x0f, 0x82, UInt8(physicalAddress >> 8), UInt8(physicalAddress & 0xff)])
        }
        return frames
    }

    func sendInputSwitch(from: Int, to: Int, physicalAddress: UInt16) throws {
        let source = try Self.sourceAddress(registers.read(0x3000, count: 16))
        guard let frames = Self.inputSwitchFrames(source: source, from: from, to: to, physicalAddress: physicalAddress) else { throw CECError.unsupportedInputRoute }
        for (index, frame) in frames.enumerated() {
            if index > 0 { sleep(0.10) }
            _ = try transmit(frame)
        }
    }

    static func reportedInput(_ frame: [UInt8], ownSource: UInt8) -> Int? {
        guard frame.count >= 2, frame[0] & 0x0f == 0x0f, frame[0] >> 4 != ownSource else { return nil }
        let path: UInt16
        switch frame[1] {
        case 0x82 where frame.count == 4 && (1...14).contains(frame[0] >> 4):
            path = UInt16(frame[2]) << 8 | UInt16(frame[3])
        case 0x80 where frame.count == 6 && frame[0] >> 4 == 0:
            path = UInt16(frame[4]) << 8 | UInt16(frame[5])
        case 0x81, 0x86:
            guard frame.count == 4, frame[0] >> 4 == 0 else { return nil }
            path = UInt16(frame[2]) << 8 | UInt16(frame[3])
        default: return nil
        }
        let input = Int(path >> 12)
        return (1...2).contains(input) ? input : nil
    }

    func queryActiveInput() throws -> Int? {
        let source = try Self.sourceAddress(registers.read(0x3000, count: 16))
        let before = try receivedFrame()
        _ = try transmit([source << 4 | 0x0f, 0x85])
        for _ in 0..<10 {
            sleep(0.05)
            if let frame = try receivedFrame(), frame != before,
               let input = Self.reportedInput(frame, ownSource: source) { return input }
        }
        return nil
    }

    private func receivedFrame() throws -> [UInt8]? {
        let info = try registers.read(0x3002, count: 1)[0]
        guard info & 0x80 != 0 else { return nil }
        let count = Int(info & 0x0f) + 1
        guard count >= 2 else { return nil }
        // Only observe the RX buffer; corercd owns its acknowledgement and IRQ.
        return try registers.read(0x3010, count: count)
    }

    func send(media: String) throws -> Bool {
        let source = try Self.sourceAddress(registers.read(0x3000, count: 16))
        guard let frames = Self.frames(media: media, source: source) else { throw CECError.unavailable }
        var firstError: Error?
        var confirmed = false
        do { confirmed = try transmit(frames[0]) } catch { firstError = error }
        sleep(0.08)
        // Always pair a possibly transmitted press with a release, even on error.
        do { _ = try transmit(frames[1]) } catch { if firstError == nil { firstError = error } }
        if let firstError { throw firstError }
        return confirmed
    }

    func sendStandby() throws -> Bool {
        let source = try Self.sourceAddress(registers.read(0x3000, count: 16))
        guard let frame = Self.standbyFrame(source: source) else { throw CECError.addressUnavailable }
        return try transmit(frame)
    }

    func sendPowerToggle() throws -> Bool {
        let source = try Self.sourceAddress(registers.read(0x3000, count: 16))
        guard let frames = Self.powerToggleFrames(source: source) else { throw CECError.addressUnavailable }
        var firstError: Error?
        var confirmed = false
        do { confirmed = try transmit(frames[0]) } catch { firstError = error }
        sleep(0.08)
        do { _ = try transmit(frames[1]) } catch { if firstError == nil { firstError = error } }
        if let firstError { throw firstError }
        return confirmed
    }

    private func transmit(_ frame: [UInt8]) throws -> Bool {
        var idle = false
        for _ in 0..<60 {
            if try registers.read(0x3003, count: 1)[0] & 0x80 == 0 { idle = true; break }
            sleep(0.01)
        }
        guard idle else { throw CECError.busy }
        try registers.write(0x3004, bytes: [0xf0])
        try registers.write(0x3020, bytes: frame)
        try registers.write(0x3003, bytes: [0x80 | UInt8(frame.count - 1)])
        for _ in 0..<80 {
            sleep(0.01)
            let flags = try registers.read(0x3004, count: 1)[0]
            if flags & 0xe0 != 0 { throw CECError.rejected(flags) }
            if flags & 0x10 != 0 { return true }
            if try registers.read(0x3003, count: 1)[0] & 0x80 == 0 {
                // corercd can consume the IRQ first; completed is not proof of ACK.
                return false
            }
        }
        throw CECError.timeout
    }
}

final class TVVolumeController {
    static let shared = TVVolumeController()
    private let queue = DispatchQueue(label: "org.ish-lab.ATVRemoteMapper.cec", qos: .userInitiated)
    private let lock = NSLock()
    private var inFlight = false
    private var powerCommandGate = CECPowerCommandGate()
    private var inputCommandGate = CECPowerCommandGate()
    private var inputToggle = CECInputToggleState(lastRequestedInput: UserDefaults.standard.integer(forKey: "cecLastRequestedHDMIInput"))
    private var nextAttempt = Date.distantPast

    static func hdmiAudioIsDefault() -> Bool {
        var property = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &device) == noErr else { return false }
        property.mSelector = kAudioDevicePropertyTransportType
        var transport: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &property, 0, nil, &size, &transport) == noErr && transport == kAudioDeviceTransportTypeHDMI
    }

    @discardableResult
    func route(_ media: String, mode: VolumeControlMode) -> Bool {
        guard ["volumeUp", "volumeDown", "mute"].contains(media),
              mode.usesCEC(hdmiAudio: Self.hdmiAudioIsDefault()) else { return false }
        lock.lock()
        guard !inFlight, Date() >= nextAttempt else { lock.unlock(); return true }
        inFlight = true
        lock.unlock()
        queue.async {
            defer { self.lock.lock(); self.inFlight = false; self.lock.unlock() }
            guard mode.usesCEC(hdmiAudio: Self.hdmiAudioIsDefault()) else { return }
            do {
                // Reopen per gesture step so wake/replug never retains a stale service.
                let confirmed = try CECVolumeSender(registers: DPCDConnection.openSingle()).send(media: media)
                print("电视音量 CEC: \(media) · \(confirmed ? "已收到总线确认" : "已发送，确认状态由系统接管")")
            } catch {
                self.lock.lock(); self.nextAttempt = Date().addingTimeInterval(2); self.lock.unlock()
                print("电视音量 CEC: \(error)")
            }
        }
        return true
    }

    @discardableResult
    func standby() -> Bool {
        lock.lock()
        guard powerCommandGate.reserve(at: Date()) else { lock.unlock(); return true }
        lock.unlock()
        queue.async {
            defer {
                self.lock.lock()
                self.powerCommandGate.complete()
                self.lock.unlock()
            }
            do {
                let confirmed = try CECVolumeSender(registers: DPCDConnection.openSingle()).sendStandby()
                print("电视电源 CEC: Standby · \(confirmed ? "已收到总线确认" : "已发送，确认状态由系统接管")")
            } catch {
                print("电视电源 CEC: \(error)")
            }
        }
        return true
    }

    @discardableResult
    func togglePower() -> Bool {
        lock.lock()
        guard powerCommandGate.reserve(at: Date()) else { lock.unlock(); return true }
        lock.unlock()
        queue.async {
            defer {
                self.lock.lock()
                self.powerCommandGate.complete()
                self.lock.unlock()
            }
            do {
                let confirmed = try CECVolumeSender(registers: DPCDConnection.openSingle()).sendPowerToggle()
                print("电视电源 CEC: Power Toggle · \(confirmed ? "已收到总线确认" : "已发送，确认状态由系统接管")")
            } catch {
                print("电视电源 CEC: \(error)")
            }
        }
        return true
    }

    @discardableResult
    func toggleHDMIInput() -> Bool {
        lock.lock()
        guard inputCommandGate.reserve(at: Date()) else { lock.unlock(); return true }
        lock.unlock()
        queue.async {
            defer {
                self.lock.lock()
                self.inputCommandGate.complete()
                self.lock.unlock()
            }
            do {
                let connection = try DPCDConnection.openSingle()
                let address = try CECHDMIAddress.currentPhysicalAddress()
                guard let connectedInput = CECHDMIAddress.directInput(address) else { throw CECError.unsupportedInputRoute }
                let sender = CECVolumeSender(registers: connection)
                let reportedInput = try sender.queryActiveInput()
                let transition = self.inputToggle.transition(reportedInput: reportedInput, connectedInput: connectedInput)
                try sender.sendInputSwitch(from: transition.from, to: transition.to, physicalAddress: address)
                self.inputToggle.didRequest(transition.to)
                UserDefaults.standard.set(transition.to, forKey: "cecLastRequestedHDMIInput")
                print("电视信号源 CEC：已请求 HDMI\(transition.from) → HDMI\(transition.to)（\(reportedInput == nil ? "按上次请求交替" : "依据 CEC 信号源反馈")），实际画面以电视为准。")
            } catch {
                print("电视信号源 CEC：\(error)")
            }
        }
        return true
    }

    func report() {
        queue.async {
            do {
                let connection = try DPCDConnection.openSingle()
                let source = try CECVolumeSender.sourceAddress(connection.read(0x3000, count: 16))
                print("电视音量 CEC 已就绪：HDMI 直连，逻辑地址 \(source) → TV。")
            } catch { print("电视音量 CEC: \(error)") }
        }
    }

    @discardableResult
    func switchToLocalAudioAndTogglePower() -> Bool {
        lock.lock()
        guard powerCommandGate.reserve(at: Date()) else { lock.unlock(); return true }
        lock.unlock()
        queue.async {
            defer {
                self.lock.lock()
                self.powerCommandGate.complete()
                self.lock.unlock()
            }
            do {
                try BuiltInAudioOutput.switchOutput()
                print("声音输出已切换到 Mac 内置扬声器。")
            } catch {
                print("内置扬声器切换失败，未发送电视电源操作：\(error)")
                return
            }
            do {
                let confirmed = try CECVolumeSender(registers: DPCDConnection.openSingle()).sendPowerToggle()
                print("电视电源操作：\(confirmed ? "总线已确认" : "已发送")；声音保留在 Mac，电视息屏效果以实机为准。")
            } catch {
                print("电视电源操作失败，声音仍保留在 Mac：\(error)")
            }
        }
        return true
    }
}
