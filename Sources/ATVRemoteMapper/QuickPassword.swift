import AppKit
import CoreGraphics
import Security
import ApplicationServices
import LocalAuthentication

enum QuickPasswordDestination: String, Codable, CaseIterable {
    case both, passwordField, lockScreen

    var title: String {
        switch self {
        case .both: return "密码框和锁屏页"
        case .passwordField: return "仅管理员 / 软件密码框"
        case .lockScreen: return "仅 Mac 锁屏密码框"
        }
    }
}

enum QuickPasswordError: Error {
    case invalidPassword, missingPassword, keychain(OSStatus), inputUnavailable

    var message: String {
        switch self {
        case .invalidPassword: return "密码不能为空，且不能包含控制字符或超过 512 个字符。"
        case .missingPassword: return "尚未设置快捷密码。"
        case .keychain: return "无法访问钥匙串，请确认登录钥匙串已解锁。"
        case .inputUnavailable: return "无法创建密码输入事件。"
        }
    }
}

enum QuickPasswordStore {
    static let service = "com.ruanruoxi.ATVRemoteMapper.quickPassword"
    static let account = "remote-shortcut"

    static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    private static var nonInteractiveQuery: [String: Any] {
        var request = query
        let context = LAContext()
        context.interactionNotAllowed = true
        request[kSecUseAuthenticationContext as String] = context
        return request
    }

    static func validate(_ password: String) throws {
        guard !password.isEmpty, password.utf16.count <= 512,
              !password.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }) else {
            throw QuickPasswordError.invalidPassword
        }
    }

    static func save(_ password: String) throws {
        try validate(password)
        var data = Data(password.utf8)
        defer { data.resetBytes(in: 0..<data.count) }
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "Remote Mapper 快捷密码"
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw QuickPasswordError.keychain(added) }
        } else if status != errSecSuccess { throw QuickPasswordError.keychain(status) }
    }

    static func containsPassword() throws -> Bool {
        var request = nonInteractiveQuery
        request[kSecReturnAttributes as String] = true
        var attributes: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &attributes)
        if status == errSecItemNotFound { return false }
        guard status == errSecSuccess else { throw QuickPasswordError.keychain(status) }
        return true
    }

    static func read() throws -> String {
        var request = nonInteractiveQuery
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        // Background input must never open an authentication dialog or change focus.
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { throw QuickPasswordError.missingPassword }
        guard status == errSecSuccess, var data = result as? Data else { throw QuickPasswordError.keychain(status) }
        defer { data.resetBytes(in: 0..<data.count) }
        guard let password = String(data: data, encoding: .utf8) else { throw QuickPasswordError.invalidPassword }
        try validate(password)
        return password
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw QuickPasswordError.keychain(status) }
    }
}

enum QuickPasswordEvents {
    static func make(_ password: String) throws -> [CGEvent] {
        try characterEvents(password).flatMap { $0 }
    }

    static func characterEvents(_ password: String) throws -> [[CGEvent]] {
        try QuickPasswordStore.validate(password)
        let source = CGEventSource(stateID: .privateState)
        return try password.unicodeScalars.map { scalar -> [CGEvent] in
            let units = Array(String(scalar).utf16)
            var events: [CGEvent]
            if let (code, flags) = physicalKey(for: scalar) {
                events = MappedInputEvents.keyPress(code, modifiers: flags)
                guard !events.isEmpty else { throw QuickPasswordError.inputUnavailable }
            } else {
                guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else {
                    throw QuickPasswordError.inputUnavailable
                }
                down.flags = []
                up.flags = []
                events = [down, up]
            }
            for event in events where event.type == .keyDown || event.type == .keyUp {
                units.withUnsafeBufferPointer { buffer in
                    event.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress!)
                }
            }
            return events
        }
    }

    private static func physicalKey(for scalar: Unicode.Scalar) -> (CGKeyCode, CGEventFlags)? {
        guard scalar.isASCII else { return nil }
        let text = String(scalar)
        if let code = KeyCodes.map[text.lowercased()] {
            return (code, (65...90).contains(scalar.value) ? .maskShift : [])
        }
        if text == " " { return (0x31, []) }
        let shifted = ["!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0", "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/", "~": "`"]
        if let base = shifted[text], let code = KeyCodes.map[base] { return (code, .maskShift) }
        return nil
    }
}

enum QuickPasswordTargetPolicy {
    enum Target: Equatable { case passwordField, lockScreen }

    static func target(_ destination: QuickPasswordDestination, locked: Bool, secureField: Bool) -> Target? {
        if locked { return destination == .passwordField ? nil : .lockScreen }
        return destination != .lockScreen && secureField ? .passwordField : nil
    }

    static func allows(_ destination: QuickPasswordDestination, locked: Bool, secureField: Bool) -> Bool {
        target(destination, locked: locked, secureField: secureField) != nil
    }
}

final class QuickPasswordInput {
    static let shared = QuickPasswordInput()
    private var lastInput = -Double.infinity

    private static var locked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    private static func focusedPasswordField() -> (AXUIElement, pid_t)? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let field = unsafeBitCast(raw, to: AXUIElement.self)
        var subrole: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole) == .success,
              subrole as? String == "AXSecureTextField" else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(field, &pid) == .success, pid > 0 else { return nil }
        return (field, pid)
    }

    func request(destination: QuickPasswordDestination) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastInput >= 2 else { return }
        lastInput = now
        let initialLock = Self.locked
        let initialFocus = initialLock ? nil : Self.focusedPasswordField()
        guard let target = QuickPasswordTargetPolicy.target(destination, locked: initialLock, secureField: initialFocus != nil) else {
            print(destination == .lockScreen ? "快捷密码：当前未锁屏，未输入。" : "快捷密码：当前不是密码输入框，未输入。")
            return
        }
        do {
            let characters = try QuickPasswordEvents.characterEvents(QuickPasswordStore.read())
            // Recheck the destination for every character; never fall back to another window.
            for events in characters {
                if target == .lockScreen {
                    guard Self.locked else { print("快捷密码：锁屏状态已变化，已停止输入。"); return }
                    events.forEach { $0.post(tap: .cghidEventTap) }
                } else {
                    guard !Self.locked, let initialFocus, let focus = Self.focusedPasswordField(),
                          focus.1 == initialFocus.1, CFEqual(focus.0, initialFocus.0) else {
                        print("快捷密码：输入焦点已变化，已停止输入。")
                        return
                    }
                    events.forEach { $0.post(tap: .cghidEventTap) }
                }
            }
            print(target == .lockScreen ? "快捷密码：已向锁屏页发送输入，不自动回车。" : "快捷密码：已向密码框发送输入，不自动回车。")
        } catch {
            print("快捷密码：\((error as? QuickPasswordError)?.message ?? "输入失败")")
        }
    }
}

final class QuickPasswordSettingsView: NSView {
    private let passwordField = NSSecureTextField()
    private let status = WorkspaceUI.label("", size: 12, color: .secondaryLabelColor)
    private let save = WorkspaceButton("存入钥匙串", symbol: "key.fill")
    private let remove = WorkspaceButton("删除快捷密码", symbol: "trash", iconOnly: true)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        passwordField.translatesAutoresizingMaskIntoConstraints = false
        passwordField.placeholderString = "输入新密码"
        passwordField.setAccessibilityLabel("快捷密码")
        passwordField.bezelStyle = .roundedBezel
        passwordField.font = .systemFont(ofSize: 13)
        passwordField.maximumNumberOfLines = 1
        let passwordSlot = WorkspaceUI.container()
        passwordSlot.addSubview(passwordField)
        WorkspaceUI.pin(passwordField, to: passwordSlot)
        passwordSlot.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let row = SettingsForm.row(title: "新密码", control: passwordSlot)
        let actions = NSStackView(views: [save, remove])
        actions.spacing = 10
        actions.translatesAutoresizingMaskIntoConstraints = false
        save.onPress = { [weak self] in self?.savePassword() }
        remove.onPress = { [weak self] in self?.removePassword() }
        for view in [row, actions, status] { addSubview(view) }
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            actions.trailingAnchor.constraint(equalTo: trailingAnchor),
            actions.topAnchor.constraint(equalTo: row.bottomAnchor, constant: 12),
            actions.heightAnchor.constraint(equalToConstant: 32),
            remove.widthAnchor.constraint(equalToConstant: 32),
            save.widthAnchor.constraint(equalToConstant: 144),
            status.leadingAnchor.constraint(equalTo: leadingAnchor),
            status.trailingAnchor.constraint(equalTo: trailingAnchor),
            status.topAnchor.constraint(equalTo: actions.bottomAnchor, constant: 20),
            status.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])
        refreshStatus()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func refreshStatus() {
        do {
            let exists = try QuickPasswordStore.containsPassword()
            status.stringValue = exists ? "已保存到登录钥匙串" : "尚未设置密码"
            status.textColor = exists ? .systemGreen : .secondaryLabelColor
            remove.isEnabled = exists
        } catch {
            status.stringValue = "钥匙串暂不可用"
            status.textColor = .systemOrange
        }
    }

    private func savePassword() {
        do {
            try QuickPasswordStore.save(passwordField.stringValue)
            passwordField.stringValue = ""
            window?.makeFirstResponder(nil)
            refreshStatus()
            WorkspaceMotion.acknowledge(status)
        } catch {
            status.stringValue = (error as? QuickPasswordError)?.message ?? "保存失败"
            status.textColor = .systemRed
        }
    }

    private func removePassword() {
        do {
            try QuickPasswordStore.remove()
            passwordField.stringValue = ""
            refreshStatus()
        } catch {
            status.stringValue = "删除失败，请检查钥匙串。"
            status.textColor = .systemRed
        }
    }
}
