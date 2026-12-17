import Darwin
import Foundation

struct TVNetworkConfiguration: Codable, Equatable {
    var address: String
    var expectedModel: String? = nil

    func endpoint() throws -> String {
        let parts = address.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { throw TVNetworkInputError.invalidAddress }
        let octets = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4, octets.allSatisfy({ !$0.isEmpty && $0.allSatisfy({ $0.isASCII && $0.isNumber }) }),
              let a = Int(octets[0]), let b = Int(octets[1]), let c = Int(octets[2]), let d = Int(octets[3]),
              [a, b, c, d].allSatisfy({ (0...255).contains($0) }),
              a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168) else { throw TVNetworkInputError.invalidAddress }
        let rawPort = parts.count == 2 ? String(parts[1]) : "5555"
        guard !rawPort.isEmpty, rawPort.allSatisfy({ $0.isASCII && $0.isNumber }),
              let port = Int(rawPort), (1...65535).contains(port) else { throw TVNetworkInputError.invalidAddress }
        return "\(a).\(b).\(c).\(d):\(port)"
    }
}

enum TVNetworkInputError: Error, LocalizedError {
    case invalidAddress, missingHelper, connection, timeout, unsupportedModel, currentInputUnavailable, switchFailed, notConfirmed

    var errorDescription: String? {
        switch self {
        case .invalidAddress: return "电视地址应为局域网 IPv4 地址，可附加端口号。"
        case .missingHelper: return "电视网络控制组件缺失。"
        case .connection: return "电视调试连接不可用，请检查电视地址、网络和已有授权。"
        case .timeout: return "电视网络请求超时，已停止本次操作。"
        case .unsupportedModel: return "电视型号与配置不符，未切换信号源。"
        case .currentInputUnavailable: return "无法确认电视桌面或 HDMI1 / HDMI2 画面，未盲目切换。"
        case .switchFailed: return "电视未接受信号源切换请求。"
        case .notConfirmed: return "已发送切换请求，但电视实际输入源未确认，未记为成功。"
        }
    }
}

protocol TVADBAccess {
    func prepare(endpoint: String) throws
    func shell(_ arguments: [String], endpoint: String) throws -> String
}

struct TVADBClient: TVADBAccess {
    let executableURL: URL

    static func bundled() throws -> TVADBClient {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/adb")
        guard FileManager.default.isExecutableFile(atPath: url.path) else { throw TVNetworkInputError.missingHelper }
        return TVADBClient(executableURL: url)
    }

    func prepare(endpoint: String) throws {
        let state = try run(["-s", endpoint, "get-state"], timeout: 3)
        if state.status == 0 && state.output.trimmingCharacters(in: .whitespacesAndNewlines) == "device" { return }
        _ = try run(["connect", endpoint], timeout: 5)
        let connected = try run(["-s", endpoint, "get-state"], timeout: 3)
        guard connected.status == 0, connected.output.trimmingCharacters(in: .whitespacesAndNewlines) == "device" else {
            throw TVNetworkInputError.connection
        }
    }

    func shell(_ arguments: [String], endpoint: String) throws -> String {
        let result = try run(["-s", endpoint, "shell"] + arguments, timeout: 6)
        guard result.status == 0 else { throw TVNetworkInputError.connection }
        return result.output
    }

    private func run(_ arguments: [String], timeout: TimeInterval) throws -> (status: Int32, output: String) {
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else { throw TVNetworkInputError.missingHelper }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("atv-tv-\(UUID().uuidString).log")
        guard FileManager.default.createFile(atPath: url.path, contents: nil,
            attributes: [.posixPermissions: NSNumber(value: 0o600)]) else { throw TVNetworkInputError.connection }
        defer { try? FileManager.default.removeItem(at: url) }
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            if process.isRunning { process.terminate() }
            if finished.wait(timeout: .now() + 0.5) == .timedOut {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                _ = finished.wait(timeout: .now() + 1)
            }
            throw TVNetworkInputError.timeout
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard (attributes[.size] as? NSNumber)?.intValue ?? Int.max <= 1_048_576 else { throw TVNetworkInputError.connection }
        let data = try Data(contentsOf: url)
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

struct TVNetworkInputSwitcher {
    let adb: TVADBAccess
    var sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }

    static func activeInput(_ dump: String) -> Int? {
        var inSessions = false
        var ids = Set<String>()
        for rawLine in dump.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("sessionStateMap:") { inSessions = true; continue }
            if inSessions && line.hasPrefix("mCallbacks:") { break }
            guard inSessions, line.hasPrefix("inputId: ") else { continue }
            ids.insert(String(line.dropFirst("inputId: ".count)))
        }
        guard ids.count == 1 else { return nil }
        switch ids.first {
        case "com.mediatek.tvinput/.hdmi.HDMIInputService/HW5": return 1
        case "com.mediatek.tvinput/.hdmi.HDMIInputService/HW6": return 2
        default: return nil
        }
    }

    static func switchArguments(input: Int) throws -> [String] {
        guard (1...2).contains(input) else { throw TVNetworkInputError.switchFailed }
        return ["am", "start", "-W", "--user", "0", "-n", "com.xiaomi.mitv.tvplayer/.ExternalSourceActivity",
                "-a", "com.xiaomi.mitv.tvplayer.EXTSRC_PLAY", "--ei", "input", String(22 + input)]
    }

    private static func component(in line: String) -> String? {
        guard let range = line.range(of: "[A-Za-z0-9_.$]+/[A-Za-z0-9_.$]+", options: .regularExpression) else { return nil }
        let parts = line[range].split(separator: "/", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let activity = parts[1].hasPrefix(".") ? String(parts[0]) + parts[1] : String(parts[1])
        return "\(parts[0])/\(activity)"
    }

    static func isHomeScreen(_ activityDump: String, resolvedHome: String? = nil) -> Bool {
        let lines = activityDump.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let top = lines.filter { $0.hasPrefix("topResumedActivity=") }
        let resumed = top.isEmpty ? lines.filter { $0.hasPrefix("mResumedActivity:") || $0.hasPrefix("mResumedActivity=") } : top
        let foreground = Set(resumed.compactMap { component(in: $0) })
        guard foreground.count == 1, let front = foreground.first else { return false }
        // This TV's custom launcher is deliberately not the system HOME handler.
        let knownHomes = ["com.gathin.tvhome/com.gathin.tvhome.MainActivity",
                          "com.mitv.tvhome/com.mitv.tvhome.MainActivityUserMode"]
        if knownHomes.contains(front) { return true }
        guard let resolvedHome else { return false }
        let homes = Set(resolvedHome.split(whereSeparator: \.isNewline).compactMap { component(in: String($0)) })
        return homes.count == 1 && homes.contains(front)
    }

    static func transitionLabel(from: Int, to: Int) -> String {
        "\(from == 0 ? "电视桌面" : "HDMI\(from)") → HDMI\(to)"
    }

    func toggle(_ configuration: TVNetworkConfiguration) throws -> (from: Int, to: Int) {
        let endpoint = try configuration.endpoint()
        try adb.prepare(endpoint: endpoint)
        let model = try adb.shell(["getprop", "ro.product.model"], endpoint: endpoint).trimmingCharacters(in: .whitespacesAndNewlines)
        guard model == "MiTV-MFFU0", model == (configuration.expectedModel ?? "MiTV-MFFU0") else { throw TVNetworkInputError.unsupportedModel }
        let current: Int
        let activity = try adb.shell(["dumpsys", "activity", "activities"], endpoint: endpoint)
        if Self.isHomeScreen(activity) {
            current = 0
        } else if let input = Self.activeInput(try adb.shell(["dumpsys", "tv_input"], endpoint: endpoint)) {
            current = input
        } else {
            let home = try adb.shell(["cmd", "package", "resolve-activity", "--brief", "--user", "0",
                                      "-a", "android.intent.action.MAIN", "-c", "android.intent.category.HOME"], endpoint: endpoint)
            guard Self.isHomeScreen(activity, resolvedHome: home) else { throw TVNetworkInputError.currentInputUnavailable }
            current = 0
        }
        let target = current == 1 ? 2 : 1
        let response = try adb.shell(Self.switchArguments(input: target), endpoint: endpoint)
        guard !response.contains("Error:"), !response.contains("Exception"), !response.contains("Permission Denial") else {
            throw TVNetworkInputError.switchFailed
        }
        for _ in 0..<12 {
            sleep(0.25)
            if Self.activeInput(try adb.shell(["dumpsys", "tv_input"], endpoint: endpoint)) == target {
                return (current, target)
            }
        }
        throw TVNetworkInputError.notConfirmed
    }
}

final class TVNetworkInputController {
    static let shared = TVNetworkInputController()
    private let queue = DispatchQueue(label: "org.ish-lab.ATVRemoteMapper.tv-network", qos: .userInitiated)
    private let lock = NSLock()
    private var inFlight = false

    func toggle(_ configuration: TVNetworkConfiguration?) {
        guard let configuration else { print("电视网络：尚未设置电视地址。"); return }
        lock.lock()
        guard !inFlight else { lock.unlock(); return }
        inFlight = true
        lock.unlock()
        queue.async {
            defer { self.lock.lock(); self.inFlight = false; self.lock.unlock() }
            do {
                let result = try TVNetworkInputSwitcher(adb: TVADBClient.bundled()).toggle(configuration)
                print("电视网络：\(TVNetworkInputSwitcher.transitionLabel(from: result.from, to: result.to))，电视实际输入会话已确认。")
            } catch {
                print("电视网络：\(error.localizedDescription)")
            }
        }
    }
}
