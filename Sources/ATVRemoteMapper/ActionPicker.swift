import AppKit

struct ActionChoice {
    let title: String
    let symbol: String
    let action: Action
    let group: String

    static func choices(for key: InputKey, slot: GestureSlot) -> [ActionChoice] {
        let remote = key.legacy != nil
        var result: [ActionChoice] = []
        func add(_ group: String, _ name: String, _ icon: String, _ action: Action) {
            result.append(ActionChoice(title: name, symbol: icon, action: action, group: group))
        }
        let nativePlay = key.id == "12:205=1" && slot == .tap
        add("常用", nativePlay ? "播放 / 暂停" : "无动作", nativePlay ? "playpause.fill" : "minus.circle", Action(type: "none"))
        if slot == .hold && key.id == "12:4=1" { add("常用","按住说话","mic.fill",Action(type: "voiceInputHold")) }
        for (name, icon, value) in [("回车","return","return"),("空格","space","space"),("删除","delete.left","delete"),("Esc","escape","escape"),
                                   ("上","arrow.up","up"),("下","arrow.down","down"),("左","arrow.left","left"),("右","arrow.right","right")] {
            add("常用",name,icon,Action(type: "key", key: value))
        }
        for (name, icon, letter, modifier) in [("复制","doc.on.doc","c","command"),("粘贴","doc.on.clipboard","v","command"),
                                               ("关闭窗口","xmark.rectangle","w","command"),("返回上一页","chevron.backward","[","command"),
                                               ("Control + M","mic","m","control")] {
            add("常用",name,icon,Action(type: "keyCombo", key: letter, modifiers: [modifier]))
        }
        add("鼠标","鼠标左键","computermouse",Action(type: "mouseClick", button: "left"))
        add("鼠标","鼠标右键","computermouse.fill",Action(type: "mouseClick", button: "right"))
        add("鼠标","鼠标返回","arrow.uturn.backward",Action(type: "mouseBack"))
        add("鼠标","滚轮向上","arrow.up.to.line",Action(type: "scroll", wheel: 1))
        add("鼠标","滚轮向下","arrow.down.to.line",Action(type: "scroll", wheel: -1))
        if remote {
            add("鼠标","触摸板开关","hand.draw",Action(type: "toggleTouchMouse"))
            add("鼠标","关闭触摸板","hand.raised",Action(type: "disableTouchMouse"))
        }
        add("电视","音量加","speaker.plus.fill",Action(type: "media", media: "volumeUp"))
        add("电视","音量减","speaker.minus.fill",Action(type: "media", media: "volumeDown"))
        add("电视","静音","speaker.slash.fill",Action(type: "media", media: "mute"))
        add("电视","电视电源开关","power",Action(type: "cecPowerToggle"))
        add("电视","关闭电视","tv",Action(type: "cecStandby"))
        add("电视","切换 HDMI 1 / 2 · CEC","cable.connector",Action(type: "cecInputToggle"))
        add("电视","本机声音 + 电视电源","hifispeaker",Action(type: "localAudioAndTVPower"))
        if remote {
            add("系统","语音输入","mic",Action(type: "voiceInput"))
            add("系统","ChatGPT 语音","waveform",Action(type: "chatGPTVoice"))
            add("系统","关闭显示器","display",Action(type: "displaySleep"))
            add("系统","电脑休眠","moon",Action(type: "systemSleep"))
            if key.id == "12:205=1" && slot == .twice {
                add("系统","快捷输入密码","key",Action(type: "quickPassword"))
            }
        }
        return result
    }

    static func describe(_ action: Action, nativePlay: Bool = false) -> String {
        switch action.type {
        case "key", "keyCombo":
            let aliases = ["command":"⌘","cmd":"⌘","meta":"⌘","control":"⌃","ctrl":"⌃","option":"⌥","alt":"⌥","shift":"⇧"]
            let prefix = (action.modifiers ?? []).map { aliases[$0.lowercased()] ?? $0 }.joined(separator: " ")
            let name = action.key ?? ""
            let display = ["return":"回车 ↩","escape":"Esc","delete":"删除 ⌫","tab":"Tab ⇥","space":"空格","fn":"Fn",
                           "left":"←","right":"→","up":"↑","down":"↓"][name] ?? name.uppercased()
            return prefix.isEmpty ? display : prefix + " " + display
        case "none" where nativePlay: return "播放 / 暂停"
        case "scroll": return (action.wheel ?? 1) < 0 ? "滚轮向下" : "滚轮向上"
        case "media": return ["volumeUp":"音量加","volumeDown":"音量减","mute":"静音"][action.media ?? ""] ?? "媒体控制"
        case "voiceInputHold": return "按住说话"
        case "tvNetworkInputToggle": return "切换 HDMI 1 / 2 · 网络"
        case "cecInputToggle": return "切换 HDMI 1 / 2 · CEC"
        default: return MapperWorkspace.actionLabel(action)
        }
    }
}

final class ShortcutRecorder: NSButton {
    var onRecord: ((Action) -> Void)?
    private(set) var recording = false
    override var acceptsFirstResponder: Bool { true }

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        controlSize = .large
        image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: nil)
        imagePosition = .imageLeading
        translatesAutoresizingMaskIntoConstraints = false
        target = self
        action = #selector(toggle)
        finish()
    }

    required init?(coder: NSCoder) { fatalError() }

    static func shortcut(code: UInt16, flags: NSEvent.ModifierFlags) -> Action? {
        guard let key = KeyCodes.map.first(where: { $0.value == code })?.key else { return nil }
        let options: [(NSEvent.ModifierFlags, String)] = [(.control,"control"),(.option,"option"),(.shift,"shift"),(.command,"command")]
        let modifiers = options.compactMap { flags.contains($0.0) ? $0.1 : nil }
        return modifiers.isEmpty ? Action(type: "key", key: key) : Action(type: "keyCombo", key: key, modifiers: modifiers)
    }

    @objc private func toggle() {
        if recording { finish(); return }
        guard window?.makeFirstResponder(self) == true else { return }
        recording = true
        title = "正在录制…"
        bezelColor = .controlAccentColor
    }

    private func finish() {
        recording = false
        title = "录制快捷键"
        bezelColor = nil
    }

    override func resignFirstResponder() -> Bool {
        finish()
        return super.resignFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording, event.type == .keyDown, window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        keyDown(with: event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { super.keyDown(with: event); return }
        guard !event.isARepeat else { return }
        if event.keyCode == 53 { finish(); return }
        guard let action = Self.shortcut(code: event.keyCode, flags: event.modifierFlags) else {
            title = "暂不支持此按键"
            return
        }
        finish()
        onRecord?(action)
    }
}

final class ActionPicker: NSViewController, NSSearchFieldDelegate {
    var onPick: ((Action) -> Void)?
    private let choices: [ActionChoice]
    private let current: Action
    private let heading: String
    private let search = NSSearchField()
    private let recorder = ShortcutRecorder()
    private let results = WorkspaceUI.container()
    private let groups: [String]
    private let tabs: NSSegmentedControl

    init(key: InputKey, slot: GestureSlot, current: Action) {
        self.current = current
        heading = key.title + " · " + slot.name
        choices = ActionChoice.choices(for: key, slot: slot)
        groups = key.legacy == nil ? ["常用","鼠标","电视"] : ["常用","鼠标","电视","系统"]
        tabs = NSSegmentedControl(labels: groups, trackingMode: .selectOne, target: nil, action: nil)
        super.init(nibName: nil, bundle: nil)
        let initial = choices.first { $0.action == current }?.group ?? "常用"
        tabs.selectedSegment = groups.firstIndex(of: initial) ?? 0
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0,y: 0,width: 348,height: 410))
        let title = WorkspaceUI.label(heading, size: 15, weight: .semibold)
        search.placeholderString = "搜索所有动作"
        search.delegate = self
        tabs.segmentDistribution = .fillEqually
        tabs.target = self
        tabs.action = #selector(changeGroup)
        recorder.onRecord = { [weak self] in self?.onPick?($0) }
        for control in [title, search, tabs, recorder, results] {
            control.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(control)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            title.topAnchor.constraint(equalTo: view.topAnchor, constant: 22),
            recorder.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            recorder.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            recorder.widthAnchor.constraint(equalToConstant: 158),
            search.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            search.trailingAnchor.constraint(equalTo: recorder.trailingAnchor),
            search.topAnchor.constraint(equalTo: view.topAnchor, constant: 59),
            tabs.leadingAnchor.constraint(equalTo: search.leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: search.trailingAnchor),
            tabs.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 12),
            results.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 10),
            results.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
            results.leadingAnchor.constraint(equalTo: search.leadingAnchor),
            results.trailingAnchor.constraint(equalTo: search.trailingAnchor)
        ])
        render()
    }

    @objc private func changeGroup() {
        search.stringValue = ""
        render()
    }

    func controlTextDidChange(_ obj: Notification) { render() }

    private func render() {
        results.subviews.forEach { $0.removeFromSuperview() }
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = choices.filter {
            query.isEmpty ? $0.group == groups[tabs.selectedSegment] :
                ($0.title + $0.group + ActionChoice.describe($0.action)).localizedCaseInsensitiveContains(query)
        }
        let rows = matches.map { choice -> NSView in
            let selected = choice.action == current
            let button = WorkspaceButton(choice.title, symbol: choice.symbol) { [weak self] in self?.onPick?(choice.action) }
            button.alignment = .left
            button.bezelStyle = .recessed
            button.showsBorderOnlyWhileMouseInside = true
            button.contentTintColor = selected ? .controlAccentColor : .labelColor
            button.heightAnchor.constraint(equalToConstant: 32).isActive = true
            button.setAccessibilityValue(selected ? "已选择" : "")
            let suffix = selected ? "✓" : choice.action.type == "keyCombo" ? ActionChoice.describe(choice.action) : ""
            if !suffix.isEmpty {
                let hint = WorkspaceUI.label(suffix, size: 13, weight: .medium, color: selected ? .controlAccentColor : .secondaryLabelColor)
                button.addSubview(hint)
                hint.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -10).isActive = true
                hint.centerYAnchor.constraint(equalTo: button.centerYAnchor).isActive = true
            }
            return button
        }
        if rows.isEmpty {
            let label = WorkspaceUI.label("没有匹配的动作", color: .secondaryLabelColor)
            results.addSubview(label)
            label.centerXAnchor.constraint(equalTo: results.centerXAnchor).isActive = true
            label.centerYAnchor.constraint(equalTo: results.centerYAnchor).isActive = true
        } else {
            let list = SettingsForm.scrollView(sections: rows, spacing: 2)
            results.addSubview(list)
            WorkspaceUI.pin(list, to: results)
        }
    }
}
