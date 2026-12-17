import CoreAudio
import Darwin
import Foundation

private let base = "/Library/Application Support/ATVRemoteMapperMicrophone"
private let domain = "/Library/Preferences/com.apple.MobileBluetooth.debug"
private let deviceUID = "SiriRemoteMic_UID"
private var interrupted: sig_atomic_t = 0

private func propertyString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                           mElement: kAudioObjectPropertyElementMain)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
    return value?.takeRetainedValue() as String?
}

private func devices() -> [AudioObjectID] {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                           mScope: kAudioObjectPropertyScopeGlobal,
                                           mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
          size > 0, size <= 65536, size % 4 == 0 else { return [] }
    var values = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    let status = values.withUnsafeMutableBytes {
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, $0.baseAddress!)
    }
    return status == noErr ? values : []
}

private func micDevice() -> AudioObjectID? {
    devices().first { propertyString($0, kAudioDevicePropertyDeviceUID) == deviceUID }
}

private func deviceRunning(_ device: AudioObjectID) -> Bool {
    var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                           mScope: kAudioObjectPropertyScopeGlobal,
                                           mElement: kAudioObjectPropertyElementMain)
    var running: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr && running != 0
}

private func log(_ message: String) {
    fputs("[ATVRemoteMic] \(message)\n", stderr)
    fflush(stderr)
}

private enum ServiceError: Error { case operation(String) }

private func stop(_ process: Process?) {
    guard let process, process.isRunning else { return }
    process.terminate()
    let deadline = Date().addingTimeInterval(1.5)
    while process.isRunning && Date() < deadline { usleep(10000) }
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    process.waitUntilExit()
}

@discardableResult
private func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 5) throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    let deadline = Date().addingTimeInterval(timeout)
    while process.isRunning && Date() < deadline { usleep(10000) }
    guard !process.isRunning else {
        stop(process)
        throw ServiceError.operation("command timed out: \(URL(fileURLWithPath: path).lastPathComponent)")
    }
    process.waitUntilExit()
    return process.terminationStatus
}

private final class CaptureService {
    private let state = base + "/State"
    private let packetLogger = base + "/packetlogger"
    private var router: Process?
    private var capture: Process?
    private var captureFile: FileHandle?
    private var remoteAddress = ""
    private var lastDemand = Date.distantPast
    private var retryAfter = Date.distantPast
    private var tracing = false

    private func savePIDs() throws {
        let pids = ["router": router?.processIdentifier ?? 0, "capture": capture?.processIdentifier ?? 0]
        try JSONEncoder().encode(pids).write(to: URL(fileURLWithPath: state + "/children.json"), options: .atomic)
    }

    private func stopLeftovers() {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: state + "/children.json")),
              let pids = try? JSONDecoder().decode([String: Int32].self, from: data) else { return }
        for (name, pid) in pids where pid > 1 {
            var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
            let actual = String(cString: buffer)
            let expected = name == "capture" ? packetLogger : base + "/srm_router"
            if actual == expected { kill(pid, SIGKILL) }
        }
    }

    func restore() throws {
        let marker = state + "/restore.json"
        guard FileManager.default.fileExists(atPath: marker) else { tracing = false; return }
        let data = try Data(contentsOf: URL(fileURLWithPath: marker))
        let existed = try JSONDecoder().decode([String: Bool].self, from: data)["existed"] == true
        if existed {
            // defaults import merges keys, so remove the capture-time values first.
            _ = try run("/usr/bin/defaults", ["delete", domain])
        }
        let result = try run("/usr/bin/defaults", existed
                            ? ["import", domain, state + "/bluetooth-prior.plist"]
                            : ["delete", domain])
        if result != 0 {
            let stillExists = try run("/usr/bin/defaults", ["read", domain]) == 0
            if existed || stillExists {
                throw ServiceError.operation("could not restore Bluetooth debug preferences")
            }
        }
        guard try run("/usr/bin/killall", ["-30", "bluetoothd"]) == 0 else {
            throw ServiceError.operation("could not reload Bluetooth debug preferences")
        }
        try FileManager.default.removeItem(atPath: marker)
        try? FileManager.default.removeItem(atPath: state + "/bluetooth-prior.plist")
        tracing = false
        log("Bluetooth tracing restored")
    }

    private func enableTracing() throws {
        guard !tracing else { return }
        try restore()
        let existed = try run("/usr/bin/defaults", ["read", domain]) == 0
        if !existed && FileManager.default.fileExists(atPath: domain + ".plist") {
            throw ServiceError.operation("unreadable existing Bluetooth preferences")
        }
        if existed {
            guard try run("/usr/bin/defaults", ["export", domain, state + "/bluetooth-prior.plist"]) == 0 else {
                throw ServiceError.operation("could not back up Bluetooth preferences")
            }
        }
        try JSONEncoder().encode(["existed": existed])
            .write(to: URL(fileURLWithPath: state + "/restore.json"), options: .atomic)
        guard try run("/usr/bin/defaults", ["write", domain, "HCITraces", "-dict-add",
                  "StackDebugEnabled", "-bool", "true", "HCILiveTraces", "-bool", "true",
                  "HCIFileTraces", "-bool", "false", "RawAudioTrace", "-bool", "true",
                  "HIDTrace", "-bool", "false"]) == 0,
              try run("/usr/bin/killall", ["-30", "bluetoothd"]) == 0 else {
            throw ServiceError.operation("could not enable bounded-demand Bluetooth tracing")
        }
        tracing = true
    }

    func prepare(cleanupOnly: Bool) throws {
        umask(0o077)
        try FileManager.default.createDirectory(atPath: state, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        stopLeftovers()
        try restore()
        if cleanupOnly { return }
        let data = try Data(contentsOf: URL(fileURLWithPath: base + "/config.json"))
        let config = try JSONDecoder().decode([String: String].self, from: data)
        guard let raw = config["remoteAddress"], let address = VoiceFrameParser.normalizeAddress(raw) else {
            throw ServiceError.operation("invalid paired remote address")
        }
        remoteAddress = address
        guard try run(base + "/drop-audio-user", [address, "--initialize"]) == 0 else {
            throw ServiceError.operation("could not initialize the private audio ring")
        }
        log("Ready (fragment reassembly + private file buffer); capture off until CoreAudio demand")
    }

    private func startSession() throws {
        try enableTracing()
        // Separate open calls provide independent reader/writer offsets. Unlink before
        // either child starts, so raw Bluetooth data never has a discoverable pathname.
        let path = state + "/capture-" + UUID().uuidString
        let writeFD = open(path, O_CREAT | O_EXCL | O_NOFOLLOW | O_RDWR | O_CLOEXEC, 0o600)
        guard writeFD >= 0 else { throw ServiceError.operation("could not create private capture buffer") }
        let writer = FileHandle(fileDescriptor: writeFD, closeOnDealloc: true)
        captureFile = writer
        defer { try? FileManager.default.removeItem(atPath: path) }
        let readFD = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard readFD >= 0 else { throw ServiceError.operation("could not open private capture reader") }
        let reader = FileHandle(fileDescriptor: readFD, closeOnDealloc: true)
        defer { try? reader.close() }
        guard unlink(path) == 0 else { throw ServiceError.operation("could not unlink capture buffer") }
        let decoder = Process()
        decoder.executableURL = URL(fileURLWithPath: base + "/drop-audio-user")
        decoder.arguments = [remoteAddress]
        decoder.standardInput = reader
        decoder.standardOutput = FileHandle.nullDevice
        decoder.standardError = FileHandle.standardError
        decoder.environment = ["PATH": "/usr/bin:/bin", "HOME": "/var/empty", "LANG": "en_US.UTF-8"]
        try decoder.run()
        router = decoder
        try savePIDs()
        usleep(100000)
        guard decoder.isRunning else { throw ServiceError.operation("audio router failed to start") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: packetLogger)
        process.arguments = ["convert", "-s", "-f", "anhdr"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = writer
        process.standardError = FileHandle.nullDevice
        try process.run()
        capture = process
        try savePIDs()
        log("Microphone in use; capture started with ACL reassembly and unlinked buffer")
    }

    func tick() throws {
        if (capture != nil && capture?.isRunning == false) || (router != nil && router?.isRunning == false) {
            try stopSession()
            retryAfter = Date().addingTimeInterval(5)
            log("Capture stopped unexpectedly; retrying only while device is in use")
        }
        if let captureFile {
            var info = stat()
            guard fstat(captureFile.fileDescriptor, &info) == 0 else {
                throw ServiceError.operation("could not check capture buffer size")
            }
            if info.st_size >= 16 * 1024 * 1024 {
                try stopSession()
                log("Private capture buffer rotated at 16 MiB")
            }
        }
        let demand = micDevice().map(deviceRunning) ?? false
        if demand { lastDemand = Date() }
        if demand && capture == nil && Date() >= retryAfter {
            try startSession()
        } else if !demand && capture != nil && Date().timeIntervalSince(lastDemand) > 1 {
            try stopSession()
            log("Microphone idle; capture stopped")
        }
    }

    private func stopSession() throws {
        stop(capture)
        capture = nil
        stop(router)
        router = nil
        try? captureFile?.close()
        captureFile = nil
        try savePIDs()
        try restore()
    }

    func shutdown() throws { try stopSession() }
}

@main
enum MicrophoneServiceMain {
    static func main() {
        let option = CommandLine.arguments.dropFirst().first ?? "--devices"
        if option == "--devices" {
            for device in devices() {
                print("\(device) \(propertyString(device, kAudioDevicePropertyDeviceUID) ?? "unknown") "
                    + "\(propertyString(device, kAudioObjectPropertyName) ?? "unknown") running=\(deviceRunning(device))")
            }
            return
        }
        if option == "--set-default-input" {
            guard var device = micDevice() else { fputs("Siri Remote Mic not found\n", stderr); exit(1) }
            var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                   mScope: kAudioObjectPropertyScopeGlobal,
                                                   mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                             UInt32(MemoryLayout.size(ofValue: device)), &device) == noErr else { exit(1) }
            print("Default input: Siri Remote Mic. Output device unchanged.")
            return
        }
        guard geteuid() == 0,
              ["--serve", "--cleanup"].contains(option) else { exit(2) }
        signal(SIGTERM) { _ in interrupted = 1 }
        signal(SIGINT) { _ in interrupted = 1 }
        signal(SIGHUP) { _ in interrupted = 1 }
        let service = CaptureService()
        do {
            try service.prepare(cleanupOnly: option != "--serve")
            if option == "--cleanup" { return }
            while interrupted == 0 {
                try autoreleasepool { try service.tick() }
                usleep(200000)
            }
            try service.shutdown()
        } catch {
            log("Error: \(error)")
            do { try service.shutdown() } catch { log("RESTORE REQUIRED: \(error)") }
            exit(1)
        }
    }
}
