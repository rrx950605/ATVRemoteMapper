import AppKit
import CoreGraphics

final class ChatGPTVoiceLauncher {
    static let shared = ChatGPTVoiceLauncher()
    static let bundleIdentifier = "com.openai.codex"
    private var pending = false
    private var lastRequest = -Double.infinity

    static func usesRemoteMicOnly(foregroundBundleIdentifier: String?, doubleActionType: String?) -> Bool {
        foregroundBundleIdentifier == bundleIdentifier && doubleActionType == "chatGPTVoice"
    }

    static func shortcutEvents() -> [CGEvent] {
        // Verified in the installed ChatGPT command registry: composer.startVoiceMode.
        MappedInputEvents.keyPress(0x09, modifiers: [.maskControl, .maskShift])
    }

    func request() {
        let now = ProcessInfo.processInfo.systemUptime
        guard !pending, now - lastRequest >= 1 else { return }
        let installed = URL(fileURLWithPath: "/Applications/ChatGPT.app")
        let url = Bundle(url: installed)?.bundleIdentifier == Self.bundleIdentifier
            ? installed : NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier)
        guard let url else {
            print("ChatGPT 语音：未找到支持 Control+Shift+V 的 ChatGPT 桌面应用。")
            return
        }
        pending = true
        lastRequest = now
        let wasRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleIdentifier).isEmpty
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] app, error in
            DispatchQueue.main.async {
                guard let self else { return }
                guard let app, error == nil else {
                    self.pending = false
                    print("ChatGPT 语音：启动失败，\(error?.localizedDescription ?? "未知错误")")
                    return
                }
                let started = ProcessInfo.processInfo.systemUptime
                self.waitForActivation(app, notBefore: started + (wasRunning ? 0.35 : 2), deadline: started + 8)
            }
        }
    }

    private func waitForActivation(_ app: NSRunningApplication, notBefore: TimeInterval, deadline: TimeInterval) {
        let now = ProcessInfo.processInfo.systemUptime
        guard !app.isTerminated, now < deadline else {
            pending = false
            print("ChatGPT 语音：等待应用激活超时，未发送快捷键。")
            return
        }
        if now >= notBefore, app.isFinishedLaunching,
           NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
            // Target only ChatGPT; never send this shortcut into the previous app.
            Self.shortcutEvents().forEach { $0.postToPid(app.processIdentifier) }
            pending = false
            print("ChatGPT 语音：已发送 Control+Shift+V；是否进入语音请以 ChatGPT 窗口为准。")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.waitForActivation(app, notBefore: notBefore, deadline: deadline)
        }
    }
}
