import AppKit
import QuartzCore

enum WorkspaceMotion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func reveal(_ view: NSView, direction: CGFloat = 1) {
        guard view.window != nil else { return }
        view.wantsLayer = true
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = reduced ? 0.1 : 0.24
        view.layer?.add(fade, forKey: "workspace.reveal")
        guard !reduced else { return }
        let movement = CABasicAnimation(keyPath: "transform.translation.y")
        movement.fromValue = -8 * direction
        movement.toValue = 0
        movement.duration = 0.28
        movement.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        movement.isAdditive = true
        view.layer?.add(movement, forKey: "workspace.movement")
    }

    static func acknowledge(_ view: NSView) {
        guard !reduced else { return }
        view.wantsLayer = true
        let flash = CAKeyframeAnimation(keyPath: "opacity")
        flash.values = [0.45, 1]
        flash.duration = 0.28
        view.layer?.add(flash, forKey: "workspace.feedback")
    }
}

final class WorkspaceDeviceView: NSView {
    private let tint: NSColor
    private var hovering = false
    private var hoverArea: NSTrackingArea?
    var onPress: (() -> Void)?

    init(tint: NSColor) {
        self.tint = tint
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.5
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let base = dark ? NSColor(white: 0.17, alpha: 1) : .white
        let strength: CGFloat = (dark ? 0.14 : 0.085) + (hovering ? 0.05 : 0)
        layer?.backgroundColor = base.blended(withFraction: strength, of: tint)?.cgColor
        layer?.borderColor = (hovering ? tint.withAlphaComponent(0.55) : NSColor.labelColor.withAlphaComponent(0.11)).cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInActiveApp, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton ? hit : self
    }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

enum WorkspacePage: Int, CaseIterable {
    case overview, remote, controller, console

    var title: String {
        switch self {
        case .overview: return "控制中心"
        case .remote: return "Apple TV 遥控器"
        case .controller: return "Xbox 手柄"
        case .console: return "运行日志"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .remote: return "appletvremote.gen4"
        case .controller: return "gamecontroller"
        case .console: return "terminal"
        }
    }
}

final class WorkspaceButton: NSButton {
    var onPress: (() -> Void)?

    init(_ title: String, symbol: String, iconOnly: Bool = false, action: (() -> Void)? = nil) {
        super.init(frame: .zero)
        self.title = title
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        imagePosition = iconOnly ? .imageOnly : .imageLeading
        bezelStyle = iconOnly ? .circular : .rounded
        symbolConfiguration = .init(pointSize: iconOnly ? 14 : 12, weight: .medium)
        font = .systemFont(ofSize: 13, weight: .medium)
        toolTip = title
        onPress = action
        target = self
        self.action = #selector(pressed)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func pressed() { onPress?() }
}

final class WorkspaceNavigationButton: NSButton {
    var onPress: (() -> Void)?
    var selected = false { didSet { needsDisplay = true } }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override var isHighlighted: Bool { didSet { needsDisplay = true } }
    private var hovering = false
    private var hoverArea: NSTrackingArea?
    private let tint: NSColor

    init(page: WorkspacePage) {
        switch page {
        case .overview: tint = .systemBlue
        case .remote: tint = .systemIndigo
        case .controller: tint = .systemGreen
        case .console: tint = .systemGray
        }
        super.init(frame: .zero)
        title = page.title
        image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)
        isBordered = false
        target = self
        action = #selector(pressed)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityLabel(page.title)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func pressed() { onPress?() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInActiveApp, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        if selected || hovering || isHighlighted {
            (selected ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.12 : 0.06)).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 11, yRadius: 11).fill()
        }
        let tile = NSRect(x: 10, y: bounds.midY - 11, width: 22, height: 22)
        if !selected {
            tint.setFill()
            NSBezierPath(roundedRect: tile, xRadius: 5.5, yRadius: 5.5).fill()
        }
        let color: NSColor = selected ? .alternateSelectedControlTextColor : .labelColor
        let config = NSImage.SymbolConfiguration(pointSize: selected ? 16 : 12, weight: .medium)
            .applying(.init(paletteColors: [selected ? color : .white]))
        if let symbol = image?.withSymbolConfiguration(config) {
            symbol.draw(at: NSPoint(x: tile.midX - symbol.size.width / 2, y: tile.midY - symbol.size.height / 2),
                        from: .zero, operation: .sourceOver, fraction: 1)
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: selected ? .semibold : .regular), .foregroundColor: color
        ]
        title.draw(at: NSPoint(x: 42, y: round(bounds.midY - title.size(withAttributes: attributes).height / 2)),
                   withAttributes: attributes)
    }
}

enum WorkspaceUI {
    static func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular,
                      color: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    static func container() -> NSView {
        let view = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }

    static func pin(_ view: NSView, to parent: NSView, inset: CGFloat = 0) {
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: inset),
            view.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -inset),
            view.topAnchor.constraint(equalTo: parent.topAnchor, constant: inset),
            view.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -inset)
        ])
    }

    static var remoteImage: NSImage {
        NSImage(named: "RemotePreview")
            ?? Bundle.main.url(forResource: "RemotePreview", withExtension: "png").flatMap(NSImage.init(contentsOf:))
            ?? NSImage(systemSymbolName: "appletvremote.gen4", accessibilityDescription: "Siri Remote")
            ?? NSImage()
    }

    static var controllerImage: NSImage {
        NSImage(named: "ControllerPreview")
            ?? Bundle.main.url(forResource: "ControllerPreview", withExtension: "png").flatMap(NSImage.init(contentsOf:))
            ?? NSImage(systemSymbolName: "gamecontroller.fill", accessibilityDescription: "Xbox")
            ?? NSImage()
    }

    static func symbol(_ name: String, color: NSColor, size: CGFloat = 15) -> NSImageView {
        let view = NSImageView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        view.symbolConfiguration = .init(pointSize: size, weight: .medium)
        view.contentTintColor = color
        view.imageScaling = .scaleProportionallyDown
        view.setAccessibilityElement(false)
        return view
    }

    static func header(title: String, actions: [NSView], in parent: NSView) -> NSView {
        let header = container()
        let titleLabel = label(title, size: 22, weight: .bold)
        let tools = NSStackView(views: actions)
        tools.alignment = .centerY
        tools.spacing = 12
        tools.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(header)
        header.addSubview(titleLabel)
        header.addSubview(tools)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: parent.topAnchor, constant: 24),
            header.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: 26),
            header.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -34),
            header.heightAnchor.constraint(equalToConstant: 42),
            titleLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            tools.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            tools.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 16),
            tools.centerYAnchor.constraint(equalTo: header.centerYAnchor)
        ])
        return header
    }

    static func product(remote: Bool) -> NSImageView {
        let view = NSImageView(image: remote ? remoteImage : controllerImage)
        view.imageScaling = .scaleProportionallyUpOrDown
        view.translatesAutoresizingMaskIntoConstraints = false
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            view.setContentCompressionResistancePriority(.defaultLow, for: axis)
            view.setContentHuggingPriority(.defaultLow, for: axis)
        }
        view.setAccessibilityLabel(remote ? "Siri Remote" : "Xbox Elite Series 2 Core")
        view.wantsLayer = true
        view.layer?.shadowColor = NSColor.black.cgColor
        view.layer?.shadowOpacity = 0.20
        view.layer?.shadowOffset = CGSize(width: 0, height: -5)
        view.layer?.shadowRadius = 6
        return view
    }
}

final class SettingsCategoryView: NSView {
    let tabs: NSSegmentedControl
    let pages: [NSScrollView]
    private var selectedIndex = 0
    var onSelection: ((Int) -> Void)?

    init(categories: [(String, [NSView])]) {
        tabs = NSSegmentedControl(labels: categories.map(\.0), trackingMode: .selectOne, target: nil, action: nil)
        pages = categories.map { SettingsForm.scrollView(sections: $0.1) }
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        tabs.segmentStyle = .rounded
        tabs.segmentDistribution = .fillEqually
        tabs.selectedSegment = 0
        tabs.target = self
        tabs.action = #selector(selectionChanged)
        tabs.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tabs)
        NSLayoutConstraint.activate([
            tabs.topAnchor.constraint(equalTo: topAnchor),
            tabs.leadingAnchor.constraint(equalTo: leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: trailingAnchor),
            tabs.heightAnchor.constraint(equalToConstant: 34)
        ])
        for (index, page) in pages.enumerated() {
            addSubview(page)
            page.isHidden = index != 0
            NSLayoutConstraint.activate([
                page.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 18),
                page.leadingAnchor.constraint(equalTo: leadingAnchor),
                page.trailingAnchor.constraint(equalTo: trailingAnchor),
                page.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc func selectionChanged() {
        let next = tabs.selectedSegment
        guard pages.indices.contains(next) else { return }
        let changed = selectedIndex != next
        let direction: CGFloat = next > selectedIndex ? 1 : -1
        selectedIndex = next
        onSelection?(next)
        for (index, page) in pages.enumerated() { page.isHidden = index != next }
        if changed { WorkspaceMotion.reveal(pages[next], direction: direction) }
    }
}

final class MapperWorkspace: NSView {
    var onStart: (() -> Void)?
    var onStop: (() -> Void)?
    var onRestart: (() -> Void)?
    var onPermissions: (() -> Void)?
    var onJSON: (() -> Void)?
    var onQuit: (() -> Void)?
    var onSave: (() -> Void)?

    let statusLabel = WorkspaceUI.label("未运行", size: 12, color: .secondaryLabelColor)
    let statusIndicator = WorkspaceUI.container()
    let serviceSwitch = NSSwitch()
    let restartButton = WorkspaceButton("重启映射", symbol: "arrow.clockwise", iconOnly: true)
    let logView = NSTextView()
    let followLogs = NSButton(checkboxWithTitle: "自动滚动", target: nil, action: nil)
    private(set) var selectedPage: WorkspacePage = .overview
    private(set) var pageViews: [WorkspacePage: NSView] = [:]
    private(set) var navigationButtons: [WorkspacePage: WorkspaceNavigationButton] = [:]
    private var saveStatusLabels: [NSTextField] = []
    private var editors: [MappingEditor] = []
    private(set) var optionsChanged = false
    private var mappingValues: [String: NSTextField] = [:]
    private weak var remoteEditor: MappingEditor?
    private let remoteStatus = WorkspaceUI.label("等待连接", size: 12, color: .secondaryLabelColor)
    private let controllerStatus = WorkspaceUI.label("等待连接", size: 12, color: .secondaryLabelColor)
    private let touchStatus = WorkspaceUI.label("等待服务", size: 12)
    private let cecStatus = WorkspaceUI.label("等待检测", size: 12)
    private let permissionStatus = WorkspaceUI.label("未检查", size: 12)
    private let eventCount = WorkspaceUI.label("0 条事件", size: 11, color: .secondaryLabelColor)
    private let content = WorkspaceUI.container()
    private var logLineCount = 0
    private var touchConfiguredEnabled = true
    private var controllerConfiguredEnabled = true
    private var categoryViews: [WorkspacePage: SettingsCategoryView] = [:]
    private var previewStatuses: [WorkspacePage: NSTextField] = [:]
    private var deviceDots: [WorkspacePage: NSImageView] = [:]
    private var previewDetails: [WorkspacePage: NSTextField] = [:]
    private var pageEntryViews: [WorkspacePage: [NSView]] = [:]
    private var currentConfiguration: AppConfig?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        buildShell()
        buildOverview()
        buildConsole()
        navigate(to: .overview)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func buildShell() {
        let backdrop = NSVisualEffectView()
        backdrop.material = .windowBackground
        backdrop.blendingMode = .behindWindow
        addSubview(backdrop)
        WorkspaceUI.pin(backdrop, to: self)
        let sidebar = WorkspaceUI.container()
        let surface: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = 20
            glass.contentView = sidebar
            surface = glass
        } else {
            let effect = NSVisualEffectView()
            effect.material = .sidebar
            effect.blendingMode = .behindWindow
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 14
            effect.layer?.masksToBounds = true
            effect.addSubview(sidebar)
            surface = effect
        }
        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        addSubview(content)
        WorkspaceUI.pin(sidebar, to: surface)
        let preferredTop = surface.topAnchor.constraint(equalTo: topAnchor, constant: 40)
        preferredTop.priority = .defaultHigh
        NSLayoutConstraint.activate([
            surface.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            // Keep the glass edge below the native title-bar controls.
            surface.topAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.topAnchor, constant: 8),
            preferredTop,
            surface.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            surface.widthAnchor.constraint(equalToConstant: 209),
            content.leadingAnchor.constraint(equalTo: surface.trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyUpOrDown
        let brand = WorkspaceUI.label("Remote Mapper", size: 15, weight: .semibold)
        sidebar.addSubview(icon)
        sidebar.addSubview(brand)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 14),
            icon.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 14),
            icon.widthAnchor.constraint(equalToConstant: 36),
            icon.heightAnchor.constraint(equalToConstant: 36),
            brand.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
            brand.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            brand.trailingAnchor.constraint(lessThanOrEqualTo: sidebar.trailingAnchor, constant: -8)
        ])

        var previous: NSView = icon
        for page in WorkspacePage.allCases {
            let button = WorkspaceNavigationButton(page: page)
            button.onPress = { [weak self] in self?.navigate(to: page) }
            sidebar.addSubview(button)
            NSLayoutConstraint.activate([
                button.centerXAnchor.constraint(equalTo: sidebar.centerXAnchor),
                button.widthAnchor.constraint(equalToConstant: 184),
                button.heightAnchor.constraint(equalToConstant: 40),
                button.topAnchor.constraint(equalTo: previous.bottomAnchor, constant: page == .overview ? 26 : 6)
            ])
            navigationButtons[page] = button
            previous = button
        }

        let engineCaption = WorkspaceUI.label("映射服务", size: 13, weight: .medium)
        statusIndicator.wantsLayer = true
        statusIndicator.layer?.cornerRadius = 3.5
        serviceSwitch.translatesAutoresizingMaskIntoConstraints = false
        serviceSwitch.target = self
        serviceSwitch.action = #selector(toggleService)
        serviceSwitch.setAccessibilityLabel("映射服务")
        restartButton.onPress = { [weak self] in self?.onRestart?() }
        let permissions = WorkspaceButton("权限设置", symbol: "hand.raised", iconOnly: true) { [weak self] in self?.onPermissions?() }
        let json = WorkspaceButton("打开 JSON 配置", symbol: "curlybraces", iconOnly: true) { [weak self] in self?.onJSON?() }
        let quit = WorkspaceButton("退出 Remote Mapper", symbol: "power", iconOnly: true) { [weak self] in self?.onQuit?() }
        let utilities = NSStackView(views: [restartButton, permissions, json, quit])
        utilities.distribution = .fillEqually
        utilities.spacing = 8
        utilities.translatesAutoresizingMaskIntoConstraints = false
        let line = SettingsForm.separator()
        for view in [line, engineCaption, statusIndicator, statusLabel, serviceSwitch, utilities] { sidebar.addSubview(view) }
        NSLayoutConstraint.activate([
            utilities.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 20),
            utilities.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -20),
            utilities.heightAnchor.constraint(equalToConstant: 34),
            utilities.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -18),
            line.leadingAnchor.constraint(equalTo: utilities.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: utilities.trailingAnchor),
            line.bottomAnchor.constraint(equalTo: utilities.topAnchor, constant: -15),
            statusLabel.bottomAnchor.constraint(equalTo: line.topAnchor, constant: -18),
            statusIndicator.leadingAnchor.constraint(equalTo: utilities.leadingAnchor, constant: 2),
            statusIndicator.centerYAnchor.constraint(equalTo: statusLabel.centerYAnchor),
            statusIndicator.widthAnchor.constraint(equalToConstant: 7),
            statusIndicator.heightAnchor.constraint(equalToConstant: 7),
            statusLabel.leadingAnchor.constraint(equalTo: statusIndicator.trailingAnchor, constant: 6),
            engineCaption.leadingAnchor.constraint(equalTo: statusIndicator.leadingAnchor),
            engineCaption.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -5),
            engineCaption.topAnchor.constraint(greaterThanOrEqualTo: previous.bottomAnchor, constant: 20),
            serviceSwitch.trailingAnchor.constraint(equalTo: utilities.trailingAnchor),
            serviceSwitch.centerYAnchor.constraint(equalTo: engineCaption.bottomAnchor, constant: 2)
        ])
    }

    @objc private func toggleService() {
        if serviceSwitch.state == .on { onStart?() } else { onStop?() }
    }

    private func page(_ key: WorkspacePage) -> NSView {
        if let existing = pageViews[key] { return existing }
        let page = WorkspaceUI.container()
        content.addSubview(page)
        let preferredWidth = page.widthAnchor.constraint(equalTo: content.widthAnchor)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: content.topAnchor),
            page.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            page.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            page.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor),
            page.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor),
            page.widthAnchor.constraint(lessThanOrEqualToConstant: 1120),
            preferredWidth
        ])
        page.isHidden = key != selectedPage
        pageViews[key] = page
        return page
    }

    func navigate(to page: WorkspacePage) {
        let previous = selectedPage
        selectedPage = page
        for (key, view) in pageViews { view.isHidden = key != page }
        for (key, button) in navigationButtons {
            button.selected = key == page
            button.setAccessibilityValue(key == page ? "已选择" : "")
        }
        if previous != page, let view = pageViews[page] {
            WorkspaceMotion.reveal(view, direction: page.rawValue > previous.rawValue ? 1 : -1)
            for (index, item) in (pageEntryViews[page] ?? []).enumerated() {
                guard !WorkspaceMotion.reduced, item.window != nil else { continue }
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = 0.22 + Double(index) * 0.035
                item.wantsLayer = true
                item.layer?.add(fade, forKey: "workspace.detail")
            }
        }
        window?.title = "Remote Mapper · \(page.title)"
    }

    private func buildOverview() {
        let root = page(.overview)
        let edit = WorkspaceButton("编辑映射", symbol: "slider.horizontal.3") { [weak self] in
            self?.openRemoteSettings(category: 0)
        }
        let header = WorkspaceUI.header(title: "控制中心", actions: [edit], in: root)
        let remote = deviceItem(title: "Apple TV 遥控器", subtitle: "Siri Remote", status: remoteStatus, destination: .remote)
        let controller = deviceItem(title: "Xbox 手柄", subtitle: "Elite Series 2 Core", status: controllerStatus, destination: .controller)
        let devices = WorkspaceUI.container()
        devices.addSubview(remote)
        devices.addSubview(controller)

        let metrics = NSStackView(views: [
            statusMetric("触摸板", symbol: "hand.draw.fill", color: .systemBlue, value: touchStatus),
            statusMetric("HDMI-CEC", symbol: "tv.fill", color: .systemIndigo, value: cecStatus),
            statusMetric("系统权限", symbol: "checkmark.shield.fill", color: .systemGreen, value: permissionStatus)
        ])
        metrics.distribution = .fillEqually
        metrics.spacing = 18
        metrics.translatesAutoresizingMaskIntoConstraints = false
        let line = SettingsForm.separator()
        let title = WorkspaceUI.label("遥控器映射", size: 16, weight: .semibold)
        let grid = NSStackView()
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 0
        grid.translatesAutoresizingMaskIntoConstraints = false
        let legend = mappingRow(title: "按键", symbol: nil, keys: ["单击", "双击", "长按"])
        grid.addArrangedSubview(legend)
        legend.heightAnchor.constraint(equalToConstant: 34).isActive = true
        var firstRow: NSView?
        for (name, symbol, keys) in [
            ("确认", "circle.inset.filled", ["confirm", "doubleConfirm", "longConfirm"]),
            ("返回", "chevron.backward", ["back", "doubleBack", "longBack"]),
            ("播放 / 暂停", "playpause.fill", ["play", "doublePlay", "longPlay"]),
            ("投屏", "rectangle.on.rectangle", ["tv", "doubleTV", "longTV"]),
            ("Siri", "mic.fill", ["siri", "doubleSiri", "longSiri"]),
            ("电源", "power", ["power", "doublePower", "longPower"])
        ] {
            grid.addArrangedSubview(SettingsForm.separator())
            let row = mappingRow(title: name, symbol: symbol, keys: keys)
            grid.addArrangedSubview(row)
            if let firstRow {
                row.heightAnchor.constraint(equalTo: firstRow.heightAnchor).isActive = true
            } else {
                firstRow = row
                row.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
                row.heightAnchor.constraint(lessThanOrEqualToConstant: 58).isActive = true
            }
        }
        for row in grid.arrangedSubviews { row.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true }
        for view in [devices, metrics, line, title, grid] { root.addSubview(view) }
        let deviceHeight = devices.heightAnchor.constraint(equalTo: root.heightAnchor, multiplier: 0.27)
        deviceHeight.priority = .defaultHigh
        let gridEnd = grid.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -30)
        gridEnd.priority = .init(740)
        NSLayoutConstraint.activate([
            devices.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 22),
            devices.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            devices.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            devices.heightAnchor.constraint(greaterThanOrEqualToConstant: 170),
            devices.heightAnchor.constraint(lessThanOrEqualToConstant: 254),
            remote.topAnchor.constraint(equalTo: devices.topAnchor),
            remote.bottomAnchor.constraint(equalTo: devices.bottomAnchor),
            remote.leadingAnchor.constraint(equalTo: devices.leadingAnchor),
            remote.widthAnchor.constraint(equalTo: controller.widthAnchor),
            controller.leadingAnchor.constraint(equalTo: remote.trailingAnchor, constant: 16),
            controller.trailingAnchor.constraint(equalTo: devices.trailingAnchor),
            controller.topAnchor.constraint(equalTo: devices.topAnchor),
            controller.bottomAnchor.constraint(equalTo: devices.bottomAnchor),
            deviceHeight,
            metrics.topAnchor.constraint(equalTo: devices.bottomAnchor, constant: 20),
            metrics.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 4),
            metrics.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -4),
            metrics.heightAnchor.constraint(equalToConstant: 50),
            line.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            line.topAnchor.constraint(equalTo: metrics.bottomAnchor, constant: 18),
            title.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            title.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 24),
            grid.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 12),
            grid.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            grid.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -20),
            gridEnd
        ])
        pageEntryViews[.overview] = [devices, metrics, grid]
    }

    private func openRemoteSettings(category: Int) {
        guard let form = categoryViews[.remote], form.pages.indices.contains(category) else { return }
        form.tabs.selectedSegment = category
        form.selectionChanged()
        navigate(to: .remote)
    }

    private func mappingRow(title: String, symbol: String?, keys: [String]) -> NSView {
        let row = WorkspaceUI.container()
        let heading = symbol == nil
        let name = WorkspaceUI.label(title, size: heading ? 12 : 13, weight: .medium,
                                     color: heading ? .secondaryLabelColor : .labelColor)
        row.addSubview(name)
        if let symbol {
            let icon = WorkspaceUI.symbol(symbol, color: .secondaryLabelColor, size: 14)
            row.addSubview(icon)
            NSLayoutConstraint.activate([
                icon.widthAnchor.constraint(equalToConstant: 20),
                icon.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 2),
                icon.centerYAnchor.constraint(equalTo: row.centerYAnchor)
            ])
        }
        let values = keys.enumerated().map { index, key -> NSTextField in
            let label = WorkspaceUI.label(heading ? key : "", size: heading ? 12 : 13,
                                          weight: heading ? .medium : .regular,
                                          color: heading ? .secondaryLabelColor : .labelColor)
            label.lineBreakMode = .byTruncatingTail
            if !heading {
                mappingValues[key] = label
                let gesture = NSClickGestureRecognizer(target: self, action: #selector(editOverviewAction(_:)))
                label.tag = index
                label.identifier = NSUserInterfaceItemIdentifier(title == "播放 / 暂停" ? "播放" : title)
                label.addGestureRecognizer(gesture)
            }
            return label
        }
        let columns = SettingsForm.columns(values)
        row.addSubview(columns)
        NSLayoutConstraint.activate([
            name.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: heading ? 3 : 32),
            name.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            name.trailingAnchor.constraint(lessThanOrEqualTo: columns.leadingAnchor, constant: -8),
            columns.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: 0.78),
            columns.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            columns.trailingAnchor.constraint(equalTo: row.trailingAnchor)
        ])
        return row
    }

    @objc private func editOverviewAction(_ gesture: NSClickGestureRecognizer) {
        guard let label = gesture.view as? NSTextField, let editor = remoteEditor,
              let key = editor.draft.keys.first(where: { $0.title == label.identifier?.rawValue }),
              GestureSlot.allCases.indices.contains(label.tag) else { return }
        openRemoteSettings(category: 0)
        editor.edit(key, slot: GestureSlot.allCases[label.tag])
    }

    private func statusMetric(_ title: String, symbol: String, color: NSColor, value: NSTextField) -> NSView {
        let row = WorkspaceUI.container()
        let icon = WorkspaceUI.symbol(symbol, color: color, size: 20)
        let name = WorkspaceUI.label(title, size: 12, color: .secondaryLabelColor)
        value.font = .systemFont(ofSize: 14, weight: .medium)
        for view in [icon, name, value] { row.addSubview(view) }
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 50),
            icon.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            icon.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 30),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            name.bottomAnchor.constraint(equalTo: row.centerYAnchor, constant: -1),
            value.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            value.topAnchor.constraint(equalTo: row.centerYAnchor, constant: 1),
            value.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor)
        ])
        return row
    }

    private func deviceItem(title: String, subtitle: String, status: NSTextField, destination: WorkspacePage) -> NSView {
        let remote = destination == .remote
        let item = WorkspaceDeviceView(tint: remote ? .systemBlue : .systemTeal)
        let configure = { [weak self] in self?.navigate(to: destination) }
        item.onPress = { configure() }
        item.setAccessibilityLabel(title)
        let image = WorkspaceUI.product(remote: remote)
        if remote { image.layer?.transform = CATransform3DMakeRotation(-0.29, 0, 0, 1) }
        let name = WorkspaceUI.label(title, size: 17, weight: .semibold)
        let detail = WorkspaceUI.label(subtitle, size: 13, color: .secondaryLabelColor)
        let edit = WorkspaceButton(remote ? "配置遥控器" : "配置手柄", symbol: "chevron.forward", iconOnly: true) { configure() }
        edit.isBordered = false
        edit.contentTintColor = .secondaryLabelColor
        let dot = WorkspaceUI.symbol("circle.fill", color: .secondaryLabelColor, size: 7)
        deviceDots[destination] = dot
        status.font = .systemFont(ofSize: 12, weight: .medium)
        for view in [image, name, detail, dot, status, edit] { item.addSubview(view) }
        NSLayoutConstraint.activate([
            name.leadingAnchor.constraint(equalTo: item.leadingAnchor, constant: 24),
            name.bottomAnchor.constraint(equalTo: item.centerYAnchor, constant: -16),
            detail.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            detail.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 5),
            dot.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.centerYAnchor.constraint(equalTo: status.centerYAnchor),
            status.topAnchor.constraint(equalTo: detail.bottomAnchor, constant: 22),
            status.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 6),
            image.centerYAnchor.constraint(equalTo: item.centerYAnchor),
            image.heightAnchor.constraint(equalTo: item.heightAnchor, multiplier: remote ? 0.80 : 0.75),
            image.widthAnchor.constraint(equalTo: item.widthAnchor, multiplier: remote ? 0.24 : 0.44),
            image.trailingAnchor.constraint(equalTo: item.trailingAnchor, constant: remote ? -61 : -30),
            edit.widthAnchor.constraint(equalToConstant: 24),
            edit.heightAnchor.constraint(equalToConstant: 32),
            edit.trailingAnchor.constraint(equalTo: item.trailingAnchor, constant: -8),
            edit.centerYAnchor.constraint(equalTo: item.centerYAnchor)
        ])
        return item
    }

    func installSettings(remote: [(String, [NSView])], controller: [(String, [NSView])]) {
        buildSettingsPage(.remote, categories: remote)
        buildSettingsPage(.controller, categories: controller)
        if let currentConfiguration { updateConfiguration(currentConfiguration) }
    }

    private func buildSettingsPage(_ key: WorkspacePage, categories: [(String, [NSView])]) {
        let root = page(key)
        let isRemote = key == .remote
        let form = SettingsCategoryView(categories: categories)
        categoryViews[key] = form
        let savedStatus = WorkspaceUI.label("", size: 12, color: .secondaryLabelColor)
        savedStatus.lineBreakMode = .byTruncatingTail
        savedStatus.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        saveStatusLabels.append(savedStatus)
        let save = WorkspaceButton("保存配置", symbol: "checkmark") { [weak self] in self?.onSave?() }
        save.bezelColor = .controlAccentColor
        save.controlSize = .large
        let header = WorkspaceUI.header(title: key.title, actions: [savedStatus, save], in: root)
        let inspector = WorkspaceUI.container()
        let editor = categories.first?.1.first as? MappingEditor
        let image: NSView = editor?.device ?? WorkspaceUI.product(remote: isRemote)
        if let editor {
            editors.append(editor)
            if isRemote { remoteEditor = editor }
            editor.showBindings = { [weak form] in
                form?.tabs.selectedSegment = 0
                form?.selectionChanged()
            }
            editor.didChange = { [weak self] in self?.refreshChanges() }
            form.onSelection = { [weak editor] index in
                guard let editor else { return }
                editor.device.selected = index == 0 ? editor.selected : nil
            }
        }
        let name = WorkspaceUI.label(isRemote ? "Siri Remote" : "Xbox Elite", size: 16, weight: .semibold)
        let subtitle = WorkspaceUI.label(isRemote ? "Apple TV 4K" : "Series 2 Core", size: 12, color: .secondaryLabelColor)
        let connection = WorkspaceUI.label("等待连接", size: 12, weight: .medium, color: .secondaryLabelColor)
        previewStatuses[key] = connection
        let details = WorkspaceUI.label("", size: 12, color: .secondaryLabelColor)
        details.maximumNumberOfLines = 3
        details.lineBreakMode = .byWordWrapping
        previewDetails[key] = details
        root.addSubview(form)
        root.addSubview(inspector)
        inspector.addSubview(image)
        for label in [name, subtitle, connection, details] {
            label.alignment = .center
            inspector.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: inspector.leadingAnchor),
                label.trailingAnchor.constraint(equalTo: inspector.trailingAnchor)
            ])
        }
        let imageHeight = image.heightAnchor.constraint(equalTo: root.heightAnchor, multiplier: isRemote ? 0.57 : 0.31)
        imageHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            save.widthAnchor.constraint(equalToConstant: 124),
            form.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 23),
            form.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            form.trailingAnchor.constraint(equalTo: inspector.leadingAnchor, constant: -14),
            form.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            inspector.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            inspector.widthAnchor.constraint(equalToConstant: isRemote ? 218 : 272),
            inspector.topAnchor.constraint(equalTo: form.topAnchor, constant: isRemote ? 46 : 110),
            image.topAnchor.constraint(equalTo: inspector.topAnchor),
            image.centerXAnchor.constraint(equalTo: inspector.centerXAnchor),
            image.widthAnchor.constraint(equalTo: inspector.widthAnchor),
            image.heightAnchor.constraint(lessThanOrEqualToConstant: isRemote ? 508 : 218),
            imageHeight,
            name.topAnchor.constraint(equalTo: image.bottomAnchor, constant: 26),
            subtitle.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 5),
            connection.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 12),
            details.topAnchor.constraint(equalTo: connection.bottomAnchor, constant: 14),
            details.bottomAnchor.constraint(equalTo: inspector.bottomAnchor),
            inspector.bottomAnchor.constraint(lessThanOrEqualTo: form.bottomAnchor, constant: -16)
        ])
        pageEntryViews[key] = [form, inspector]
    }

    private func buildConsole() {
        let root = page(.console)
        let copy = WorkspaceButton("复制日志", symbol: "doc.on.doc", iconOnly: true) { [weak self] in
            guard let self else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(self.logView.string, forType: .string)
        }
        let clear = WorkspaceButton("清空日志", symbol: "trash", iconOnly: true) { [weak self] in
            self?.logView.string = ""
            self?.logLineCount = 0
            self?.eventCount.stringValue = "0 条事件"
        }
        followLogs.state = .on
        followLogs.font = .systemFont(ofSize: 12)
        followLogs.translatesAutoresizingMaskIntoConstraints = false
        let header = WorkspaceUI.header(title: "运行日志", actions: [followLogs, copy, clear], in: root)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 8
        scroll.layer?.masksToBounds = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        logView.isEditable = false
        logView.isSelectable = true
        logView.isRichText = false
        logView.backgroundColor = .textBackgroundColor
        logView.textColor = .labelColor
        logView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        logView.textContainerInset = NSSize(width: 20, height: 18)
        scroll.documentView = logView
        root.addSubview(scroll)
        root.addSubview(eventCount)
        NSLayoutConstraint.activate([
            copy.widthAnchor.constraint(equalToConstant: 32),
            clear.widthAnchor.constraint(equalToConstant: 32),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 22),
            scroll.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: eventCount.topAnchor, constant: -14),
            eventCount.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            eventCount.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -24)
        ])
    }

    func updateService(running: Bool, permissionsGranted: Bool) {
        let changed = statusLabel.stringValue != (running ? "正在运行" : "已停止")
        statusLabel.stringValue = running ? "正在运行" : "已停止"
        serviceSwitch.state = running ? .on : .off
        serviceSwitch.toolTip = running ? "停止映射" : "启动映射"
        statusIndicator.layer?.backgroundColor = (running ? NSColor.systemGreen : NSColor.systemGray).cgColor
        permissionStatus.stringValue = permissionsGranted ? "已授权" : "需要授权"
        permissionStatus.textColor = permissionsGranted ? .labelColor : .systemOrange
        if changed { WorkspaceMotion.acknowledge(statusIndicator) }
        if running {
            for label in [remoteStatus, controllerStatus] where label.stringValue == "等待服务" {
                label.stringValue = "等待连接"
            }
            if touchStatus.stringValue == "等待服务" { touchStatus.stringValue = "等待连接" }
            if !touchConfiguredEnabled { touchStatus.stringValue = "已关闭" }
            if !controllerConfiguredEnabled { controllerStatus.stringValue = "已禁用" }
        } else {
            for label in [remoteStatus, controllerStatus] {
                label.stringValue = "等待服务"
                label.textColor = .secondaryLabelColor
            }
            touchStatus.stringValue = "等待服务"
            cecStatus.stringValue = "等待检测"
        }
        syncDevicePreviews()
    }

    func appendLog(_ text: String) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.paragraphSpacing = 5
        let lines = text.split(separator: "\n")
        let buffer = NSMutableAttributedString()
        for line in lines {
            let error = line.contains("失败") || line.contains("不可用") || line.localizedCaseInsensitiveContains("failed")
            let color: NSColor = error ? .systemRed : line.hasPrefix("Listening to") ? .secondaryLabelColor : .labelColor
            buffer.append(NSAttributedString(string: String(line) + "\n", attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                .paragraphStyle: paragraph, .foregroundColor: color
            ]))
        }
        logView.textStorage?.append(buffer)
        logLineCount += lines.count
        eventCount.stringValue = "\(logLineCount) 条事件"
        if followLogs.state == .on { logView.scrollToEndOfDocument(nil) }
        for line in lines {
            if line.hasPrefix("Listening to HID device:") {
                remoteStatus.stringValue = "HID 已连接"
                remoteStatus.textColor = .systemGreen
            } else if line.hasPrefix("Device removed:") {
                remoteStatus.stringValue = "连接已断开"
                remoteStatus.textColor = .secondaryLabelColor
            } else if line.hasPrefix("Controller connected:") {
                controllerStatus.stringValue = "已连接"
                controllerStatus.textColor = .systemGreen
            } else if line.hasPrefix("Controller disconnected:") {
                controllerStatus.stringValue = "连接已断开"
                controllerStatus.textColor = .secondaryLabelColor
            } else if line.hasPrefix("Listening to Multitouch device:") || line == "Touch mouse enabled." {
                touchStatus.stringValue = "已启用"
            } else if line == "Touch mouse disabled." {
                touchStatus.stringValue = "已关闭"
            } else if line.hasPrefix("电视音量 CEC 已就绪") {
                cecStatus.stringValue = "电视已就绪"
            }
        }
        syncDevicePreviews()
    }

    private func syncDevicePreviews() {
        for (page, source) in [(WorkspacePage.remote, remoteStatus), (.controller, controllerStatus)] {
            deviceDots[page]?.contentTintColor = source.textColor
            guard let label = previewStatuses[page] else { continue }
            let changed = label.stringValue != source.stringValue
            label.stringValue = source.stringValue
            label.textColor = source.textColor
            if changed { WorkspaceMotion.acknowledge(label) }
        }
    }

    func updateConfiguration(_ config: AppConfig) {
        currentConfiguration = config
        touchConfiguredEnabled = config.effectiveTouchMouse.enabled
        controllerConfiguredEnabled = config.effectiveGameController.enabled
        let definitions: [(String, String, String, Action)] = [
            ("confirm", "12:128=1", "12:128:11=1", Action(type: "mouseClick", button: "left")),
            ("doubleConfirm", "12:128=1.double", "12:128:11=1.double", Action(type: "keyCombo", key: "v", modifiers: ["command"])),
            ("longConfirm", "12:128=1.long", "12:128:11=1.long", Action(type: "key", key: "return")),
            ("back", "1:134=1", "1:134:14=1", Action(type: "mouseBack")),
            ("doubleBack", "1:134=1.double", "1:134:14=1.double", Action(type: "key", key: "delete")),
            ("longBack", "1:134=1.long", "1:134:14=1.long", Action(type: "keyCombo", key: "w", modifiers: ["command"])),
            ("play", "12:205=1", "12:205:16=1", Action(type: "none")),
            ("doublePlay", "12:205=1.double", "12:205:16=1.double", Action(type: "none")),
            ("longPlay", "12:205=1.long", "12:205:16=1.long", Action(type: "none")),
            ("tv", "12:96=1", "12:96:8=1", Action(type: "key", key: "return")),
            ("doubleTV", "12:96=1.double", "12:96:8=1.double", Action(type: "none")),
            ("siri", "12:4=1", "12:4:13=1", Action(type: "none")),
            ("longSiri", "12:4=1.long", "12:4:13=1.long", Action(type: "voiceInputHold")),
            ("longPower", "12:48=1.long", "12:48:12=1.long", Action(type: "none")),
            ("longTV", "12:96=1.long", "12:96:8=1.long", Action(type: "toggleTouchMouse")),
            ("power", "12:48=1", "12:48:12=1", Action(type: "cecPowerToggle")),
            ("doublePower", "12:48=1.double", "12:48:12=1.double", Action(type: "none")),
            ("doubleSiri", "12:4=1.double", "12:4:13=1.double", Action(type: "none"))
        ]
        for (name, canonical, legacy, fallback) in definitions {
            let action = config.mappings[legacy] ?? config.mappings[canonical] ?? fallback
            let value = name == "play" && action.type == "none" ? "播放 / 暂停" : Self.actionLabel(action)
            mappingValues[name]?.stringValue = value
            mappingValues[name]?.textColor = value == "无动作" ? .tertiaryLabelColor : .labelColor
            mappingValues[name]?.toolTip = "编辑映射：" + value
        }
        if !config.effectiveTouchMouse.enabled { touchStatus.stringValue = "已关闭" }
        if !config.effectiveGameController.enabled { controllerStatus.stringValue = "已禁用" }
        let touch = config.effectiveTouchMouse
        let controller = config.effectiveGameController
        previewDetails[.remote]?.stringValue = "指针 \(Int(touch.fullSwipePixels)) px\n滚动 \(config.wheelStep) 行"
        previewDetails[.controller]?.stringValue = "指针速度 \(Int(controller.mouseSpeed))\nLT 精细速度 \(Int(controller.effectivePrecisionMouseSpeed))"
        syncDevicePreviews()
    }

    func markOptionsChanged() {
        optionsChanged = true
        refreshChanges()
    }

    private func refreshChanges() {
        let count = editors.reduce(0) { $0 + $1.draft.count }
        let message = optionsChanged ? "有未保存的更改" : count > 0 ? "\(count) 项按键修改未保存" : ""
        for label in saveStatusLabels {
            label.stringValue = message
            label.toolTip = message
            label.textColor = .secondaryLabelColor
        }
        window?.isDocumentEdited = !message.isEmpty
    }

    func showSaveResult(_ text: String, failed: Bool = false) {
        if !failed {
            optionsChanged = false
            if let currentConfiguration { editors.forEach { $0.draft.reload(currentConfiguration) } }
            refreshChanges()
        }
        for label in saveStatusLabels {
            label.stringValue = text
            label.toolTip = text
            label.textColor = failed ? .systemRed : .systemGreen
            WorkspaceMotion.acknowledge(label)
        }
    }

    static func actionLabel(_ action: Action) -> String {
        switch action.type {
        case "mouseClick": return action.button == "right" ? "鼠标右键" : "鼠标左键"
        case "mouseBack": return "鼠标返回"
        case "key":
            switch action.key {
            case "return", "enter": return "Return"
            case "delete": return "Delete"
            default: return action.key?.uppercased() ?? "无动作"
            }
        case "keyCombo": return ((action.modifiers ?? []).map { $0.capitalized } + [action.key?.uppercased() ?? ""]).joined(separator: " + ")
        case "media": return ["volumeUp":"音量加", "volumeDown":"音量减", "mute":"静音"][action.media ?? ""] ?? "媒体控制"
        case "scroll": return (action.wheel ?? 1) < 0 ? "滚轮向下" : "滚轮向上"
        case "toggleTouchMouse": return "触摸板开关"
        case "disableTouchMouse": return "关闭触摸板"
        case "cecPowerToggle": return "电视电源开关"
        case "cecInputToggle": return "HDMI1 / HDMI2 切换"
        case "tvNetworkInputToggle": return "HDMI1 / HDMI2 切换"
        case "localAudioAndTVPower": return "本机声音 + 电视电源"
        case "cecStandby": return "关闭电视"
        case "displaySleep": return "关闭显示器"
        case "systemSleep": return "电脑休眠"
        case "voiceInput", "voiceInputHold": return "语音输入"
        case "chatGPTVoice": return "ChatGPT 语音"
        case "quickPassword": return "快捷输入密码"
        case "none": return "无动作"
        default: return action.type
        }
    }
}
