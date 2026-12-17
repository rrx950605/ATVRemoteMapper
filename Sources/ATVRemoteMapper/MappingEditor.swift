import AppKit

enum GestureSlot: String, CaseIterable {
    case tap = "", twice = ".double", hold = ".long"
    var name: String {
        switch self { case .tap: return "单击"; case .twice: return "双击"; case .hold: return "长按" }
    }
    var symbol: String {
        switch self { case .tap: return "hand.tap"; case .twice: return "hand.tap.fill"; case .hold: return "timer" }
    }
}

struct InputKey {
    let id: String
    let legacy: String?
    let title: String
    let symbol: String
    let point: CGPoint?
    let slots: [GestureSlot]
    let defaults: [GestureSlot: Action]

    static let remote: [InputKey] = {
        func key(_ base: String, _ cookie: Int, _ title: String, _ icon: String, _ x: CGFloat, _ y: CGFloat,
                 _ defaults: [GestureSlot: Action] = [:], slots: [GestureSlot] = GestureSlot.allCases) -> InputKey {
            InputKey(id: "\(base)=1", legacy: "\(base):\(cookie)=1", title: title, symbol: icon,
                     point: CGPoint(x: x, y: y), slots: slots, defaults: defaults)
        }
        return [
            key("12:128",11,"确认","circle.inset.filled",123,201,
                [.tap: Action(type: "mouseClick", button: "left"), .twice: Action(type: "keyCombo", key: "v", modifiers: ["command"]), .hold: Action(type: "key", key: "return")]),
            key("1:134",14,"返回","chevron.backward",70,363,
                [.tap: Action(type: "mouseBack"), .twice: Action(type: "key", key: "delete"), .hold: Action(type: "keyCombo", key: "w", modifiers: ["command"])]),
            key("12:96",8,"投屏","rectangle.on.rectangle",176,363,
                [.tap: Action(type: "key", key: "return"), .hold: Action(type: "toggleTouchMouse")]),
            key("12:205",16,"播放","playpause.fill",70,466),
            key("12:4",13,"Siri","mic.fill",247,207,[.hold: Action(type: "voiceInputHold")]),
            key("12:48",12,"电源","power",198,49,[.tap: Action(type: "cecPowerToggle")]),
            key("12:66",17,"上","arrow.up",123,115,[.tap: Action(type: "key", key: "up"), .hold: Action(type: "key", key: "b")]),
            key("12:67",19,"下","arrow.down",123,289,[.tap: Action(type: "key", key: "down"), .hold: Action(type: "key", key: "h")]),
            key("12:68",20,"左","arrow.left",37,201,[.tap: Action(type: "key", key: "left")]),
            key("12:69",18,"右","arrow.right",210,201,[.tap: Action(type: "key", key: "right")]),
            key("12:233",9,"音量 +","speaker.plus.fill",176,466,slots: [.twice]),
            key("12:234",10,"音量 −","speaker.minus.fill",176,570,slots: [.twice])
        ]
    }()

    static let xbox: [InputKey] = {
        func key(_ name: String, _ title: String, _ icon: String, _ x: CGFloat, _ y: CGFloat, _ tap: Action? = nil) -> InputKey {
            InputKey(id: "gc:" + name, legacy: nil, title: title, symbol: icon,
                     point: x == 0 ? nil : CGPoint(x: x, y: y), slots: [.tap, .hold],
                     defaults: tap.map { [.tap: $0] } ?? [:])
        }
        return [
            key("buttonA","A","a.circle.fill",381,145,Action(type: "mouseClick", button: "left")),
            key("buttonB","B","b.circle.fill",433,106,Action(type: "mouseClick", button: "right")),
            key("buttonX","X","x.circle.fill",357,108,Action(type: "mouseBack")),
            key("buttonY","Y","y.circle.fill",406,65),
            key("leftThumbstick","左摇杆","l.joystick.press.down.fill",150,124),
            key("rightThumbstick","右摇杆","r.joystick.press.down.fill",275,185),
            key("up","上","arrow.up",191,179), key("down","下","arrow.down",174,241),
            key("left","左","arrow.left",155,219), key("right","右","arrow.right",210,204),
            key("leftShoulder","LB","lb.rectangle.roundedbottom.fill",180,64),
            key("rightShoulder","RB","rb.rectangle.roundedbottom.fill",500,61),
            key("leftTrigger","LT","lt.rectangle.roundedtop.fill",0,0),
            key("rightTrigger","RT","rt.rectangle.roundedtop.fill",0,0),
            key("menu","菜单","line.3.horizontal",304,112), key("options","视图","square.on.square",242,122),
            key("home","Xbox","xbox.logo",296,64)
        ]
    }()

    func value(_ slot: GestureSlot, in mappings: [String: Action]) -> Action {
        if let legacy, let value = mappings[legacy + slot.rawValue] { return value }
        return mappings[id + slot.rawValue] ?? defaults[slot] ?? Action(type: "none")
    }
}

// Keep unrelated bindings and cookie-specific entries intact until their own gesture is edited.
final class BindingDraft {
    let keys: [InputKey]
    private var saved: [String: Action]
    private var edits: [String: Action] = [:]
    var count: Int { edits.count }
    var onChange: (() -> Void)?

    init(remote: Bool, config: AppConfig) {
        keys = remote ? InputKey.remote : InputKey.xbox
        saved = config.mappings
    }

    func value(_ key: InputKey, _ slot: GestureSlot) -> Action {
        edits[key.id + slot.rawValue] ?? key.value(slot, in: saved)
    }

    func changed(_ key: InputKey, _ slot: GestureSlot) -> Bool { edits[key.id + slot.rawValue] != nil }

    func assign(_ value: Action, to key: InputKey, slot: GestureSlot) {
        guard key.slots.contains(slot) else { return }
        edits[key.id + slot.rawValue] = key.value(slot, in: saved) == value ? nil : value
        onChange?()
    }

    func revert(_ key: InputKey) {
        for slot in key.slots { edits.removeValue(forKey: key.id + slot.rawValue) }
        onChange?()
    }

    func apply(to config: inout AppConfig) {
        for key in keys {
            for slot in key.slots {
                let id = key.id + slot.rawValue
                guard let edit = edits[id] else { continue }
                config.mappings[id] = edit
                if let legacy = key.legacy { config.mappings.removeValue(forKey: legacy + slot.rawValue) }
            }
        }
    }

    func reload(_ config: AppConfig) {
        saved = config.mappings
        edits.removeAll()
        onChange?()
    }
}

// Hotspot coordinates are in the unscaled product artwork, measured from its top left.
final class DeviceMap: NSView {
    private let art: NSImageView
    private let canvas: CGSize
    private let ring = NSView()
    private var targets: [(InputKey, WorkspaceButton)] = []
    var onPick: ((InputKey) -> Void)?
    var selected: InputKey? { didSet { needsLayout = true } }

    init(remote: Bool, keys: [InputKey]) {
        art = WorkspaceUI.product(remote: remote)
        canvas = remote ? CGSize(width: 251, height: 960) : CGSize(width: 640, height: 480)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(art)
        WorkspaceUI.pin(art, to: self)
        ring.wantsLayer = true
        ring.layer?.borderColor = NSColor.white.cgColor
        ring.layer?.borderWidth = 1.5
        ring.layer?.shadowColor = NSColor.systemBlue.cgColor
        ring.layer?.shadowRadius = 6
        ring.layer?.shadowOpacity = 0.85
        ring.layer?.shadowOffset = .zero
        ring.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.54).cgColor
        addSubview(ring)
        for key in keys where key.point != nil {
            let hit = WorkspaceButton("选择" + key.title, symbol: key.symbol, iconOnly: true) { [weak self] in self?.onPick?(key) }
            hit.translatesAutoresizingMaskIntoConstraints = true
            hit.isBordered = false
            hit.image = nil
            hit.title = ""
            hit.setAccessibilityLabel("选择" + key.title)
            hit.toolTip = key.title
            addSubview(hit)
            targets.append((key, hit))
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let scale = min(bounds.width / canvas.width, bounds.height / canvas.height)
        let side = max(17, min(34, scale * (canvas.height == 960 ? 56 : 46)))
        ring.isHidden = selected?.point == nil
        for (key, button) in targets {
            guard let p = key.point else { continue }
            let center = CGPoint(x: bounds.midX + (p.x - canvas.width / 2) * scale,
                                 y: bounds.midY - (p.y - canvas.height / 2) * scale)
            let box = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
            button.frame = box
            if key.id == selected?.id {
                ring.frame = box
                ring.layer?.cornerRadius = side / 2
            }
        }
    }

    override func resetCursorRects() {
        for (_, hit) in targets { addCursorRect(hit.frame, cursor: .pointingHand) }
    }
}

private final class KeyTile: NSButton {
    let key: InputKey
    var selected = false { didSet { needsDisplay = true } }
    var dirty = false { didSet { needsDisplay = true } }
    var onPick: (() -> Void)?
    private var hovering = false
    override var isHighlighted: Bool { didSet { needsDisplay = true } }
    override var isFlipped: Bool { false }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    init(_ key: InputKey) {
        self.key = key
        super.init(frame: .zero)
        title = key.title
        isBordered = false
        image = NSImage(systemSymbolName: key.symbol, accessibilityDescription: nil)
             ?? NSImage(systemSymbolName: "gamecontroller", accessibilityDescription: nil)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityLabel(key.title)
        target = self
        action = #selector(pick)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited], owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }
    @objc private func pick() { onPick?() }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func draw(_ dirtyRect: NSRect) {
        let accent = NSColor.controlAccentColor
        let tint: NSColor = selected ? .white : .labelColor
        let fill: NSColor = selected ? accent : .labelColor.withAlphaComponent(hovering || isHighlighted ? 0.12 : 0.055)
        fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        let config = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)
            .applying(.init(paletteColors: [selected ? .white : accent]))
        if let icon = image?.withSymbolConfiguration(config) {
            icon.draw(at: CGPoint(x: bounds.midX - icon.size.width / 2, y: bounds.midY + 10 - icon.size.height / 2),
                      from: .zero, operation: .sourceOver, fraction: 1)
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: tint
        ]
        title.draw(at: CGPoint(x: bounds.midX - title.size(withAttributes: attrs).width / 2, y: bounds.midY - 21),
                   withAttributes: attrs)
        if dirty {
            (selected ? NSColor.white : accent).setFill()
            NSBezierPath(ovalIn: CGRect(x: bounds.maxX - 12, y: bounds.maxY - 12, width: 5, height: 5)).fill()
        }
    }
}

final class MappingEditor: NSView {
    let draft: BindingDraft
    let device: DeviceMap
    private let remote: Bool
    private var tiles: [KeyTile] = []
    private let title = WorkspaceUI.label("", size: 17, weight: .semibold)
    private let revert = WorkspaceButton("撤销此键修改", symbol: "arrow.uturn.backward", iconOnly: true)
    private let rows = WorkspaceUI.container()
    private var popover: NSPopover?
    private var actionButtons: [GestureSlot: NSButton] = [:]
    private(set) var selected: InputKey
    var didChange: (() -> Void)?
    var showBindings: (() -> Void)?

    init(remote: Bool, config: AppConfig) {
        self.remote = remote
        draft = BindingDraft(remote: remote, config: config)
        selected = draft.keys[0]
        device = DeviceMap(remote: remote, keys: draft.keys)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        device.onPick = { [weak self] key in
            self?.showBindings?()
            self?.select(key)
        }
        revert.onPress = { [weak self] in
            guard let self else { return }
            self.draft.revert(self.selected)
        }
        draft.onChange = { [weak self] in
            self?.refresh()
            self?.didChange?()
        }
        let heading = WorkspaceUI.label("选择按键", size: 14, weight: .semibold)
        addSubview(heading)
        heading.topAnchor.constraint(equalTo: topAnchor).isActive = true
        heading.leadingAnchor.constraint(equalTo: leadingAnchor).isActive = true
        var start = heading.bottomAnchor
        var first: KeyTile?
        for (i,key) in draft.keys.enumerated() {
            let tile = KeyTile(key)
            tile.onPick = { [weak self] in self?.select(key) }
            addSubview(tile)
            if i % 6 == 0 {
                tile.leadingAnchor.constraint(equalTo: leadingAnchor).isActive = true
                if let last = tiles.last { start = last.bottomAnchor }
            } else {
                tile.leadingAnchor.constraint(equalTo: tiles[i-1].trailingAnchor, constant: 8).isActive = true
            }
            if i % 6 == 5 { tile.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true }
            if let first { tile.widthAnchor.constraint(equalTo: first.widthAnchor).isActive = true }
            else { first = tile }
            tile.topAnchor.constraint(equalTo: start, constant: i < 6 ? 12 : 8).isActive = true
            tile.heightAnchor.constraint(equalToConstant: 62).isActive = true
            tiles.append(tile)
        }
        for view in [title, revert, rows] { addSubview(view) }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: tiles.last!.bottomAnchor, constant: 32),
            title.leadingAnchor.constraint(equalTo: leadingAnchor),
            revert.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            revert.trailingAnchor.constraint(equalTo: trailingAnchor),
            rows.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 14),
            rows.leadingAnchor.constraint(equalTo: leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: trailingAnchor),
            rows.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    func select(_ key: InputKey) {
        guard key.id != selected.id else { return }
        selected = key
        refresh()
        WorkspaceMotion.reveal(rows)
    }

    func edit(_ key: InputKey, slot: GestureSlot) {
        select(key)
        window?.contentView?.layoutSubtreeIfNeeded()
        guard let source = actionButtons[slot], source.isEnabled else { return }
        source.scrollToVisible(source.bounds)
        pick(slot, source: source)
    }

    private func refresh() {
        device.selected = selected
        for tile in tiles {
            tile.selected = tile.key.id == selected.id
            tile.dirty = tile.key.slots.contains { draft.changed(tile.key, $0) }
            tile.setAccessibilityValue(tile.selected ? "已选择" : "")
            tile.toolTip = tile.key.slots.map {
                $0.name + "  " + ActionChoice.describe(draft.value(tile.key, $0), nativePlay: tile.key.id == "12:205=1" && $0 == .tap)
            }.joined(separator: "\n")
        }
        title.stringValue = selected.title + (selected.title == "Siri" ? " 侧键" : (remote ? "键" : " 按键"))
        revert.isEnabled = selected.slots.contains { draft.changed(selected, $0) }
        rows.subviews.forEach { $0.removeFromSuperview() }
        var start = rows.topAnchor
        for slot in GestureSlot.allCases where remote || slot != .twice {
            let canEdit = selected.slots.contains(slot)
            let action = draft.value(selected, slot)
            let native = selected.id == "12:205=1" && slot == .tap
            let description = canEdit ? ActionChoice.describe(action, nativePlay: native)
                : (slot == .tap ? "调节音量" : "连续调节音量")
            let row = WorkspaceUI.container()
            let glyph = WorkspaceUI.symbol(slot.symbol, color: .secondaryLabelColor, size: 16)
            let label = WorkspaceUI.label(slot.name, size: 14, weight: .medium)
            let value = WorkspaceButton(description, symbol: canEdit ? "chevron.up.chevron.down" : "lock.fill")
            value.imagePosition = .imageTrailing
            value.controlSize = .large
            value.font = .systemFont(ofSize: 14, weight: .medium)
            value.isEnabled = canEdit
            actionButtons[slot] = value
            value.contentTintColor = draft.changed(selected, slot) ? .controlAccentColor : .labelColor
            value.setAccessibilityLabel(selected.title + " · " + slot.name + "：" + description)
            value.onPress = { [weak self, weak value] in
                guard let self, let value else { return }
                self.pick(slot, source: value)
            }
            for view in [glyph, label, value] { row.addSubview(view) }
            rows.addSubview(row)
            let line = SettingsForm.separator()
            rows.addSubview(line)
            NSLayoutConstraint.activate([
                line.topAnchor.constraint(equalTo: start),
                line.leadingAnchor.constraint(equalTo: rows.leadingAnchor),
                line.trailingAnchor.constraint(equalTo: rows.trailingAnchor),
                row.topAnchor.constraint(equalTo: line.bottomAnchor),
                row.leadingAnchor.constraint(equalTo: rows.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: rows.trailingAnchor),
                row.heightAnchor.constraint(equalToConstant: 64),
                glyph.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                glyph.widthAnchor.constraint(equalToConstant: 26),
                glyph.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                label.leadingAnchor.constraint(equalTo: glyph.trailingAnchor, constant: 10),
                label.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                value.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                value.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                value.widthAnchor.constraint(equalToConstant: 260)
            ])
            start = row.bottomAnchor
        }
        start.constraint(equalTo: rows.bottomAnchor).isActive = true
    }

    private func pick(_ slot: GestureSlot, source: NSButton) {
        let key = selected
        let controller = ActionPicker(key: key, slot: slot, current: draft.value(key, slot))
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = !WorkspaceMotion.reduced
        controller.onPick = { [weak self, weak popover] value in
            popover?.close()
            self?.draft.assign(value, to: key, slot: slot)
        }
        self.popover = popover
        popover.show(relativeTo: source.bounds, of: source, preferredEdge: .minX)
    }
}
