import AppKit
import XCTest
@testable import ATVRemoteMapper

final class MapperWorkspaceTests: XCTestCase {
    func testInputToggleActionHasReadableLabel() {
        XCTAssertEqual(MapperWorkspace.actionLabel(Action(type: "cecInputToggle")), "HDMI1 / HDMI2 切换")
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }

    private func makeWorkspace(width: CGFloat = 1180, height: CGFloat = 780) -> MapperWorkspace {
        let view = MapperWorkspace(frame: NSRect(x: 0, y: 0, width: width, height: height))
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: width),
            view.heightAnchor.constraint(equalToConstant: height)
        ])
        let field = NSTextField(string: "b")
        view.installSettings(
            remote: [("Keys", [SettingsForm.section(title: "Direction", rows: [SettingsForm.row(title: "Long up", control: field)])])],
            controller: [("Sticks", [SettingsForm.section(title: "Mouse", rows: [SettingsForm.row(title: "Speed", control: NSTextField(string: "8"))])])]
        )
        view.layoutSubtreeIfNeeded()
        return view
    }

    func testNavigationShowsOnePageAndRetainsControls() {
        let workspace = makeWorkspace()
        let remote = workspace.pageViews[.remote]
        for page in WorkspacePage.allCases {
            workspace.navigate(to: page)
            XCTAssertEqual(workspace.selectedPage, page)
            XCTAssertEqual(workspace.pageViews.values.filter { !$0.isHidden }.count, 1)
            XCTAssertEqual(workspace.navigationButtons.values.filter(\.selected).count, 1)
            XCTAssertFalse(workspace.pageViews[page]!.isHidden)
        }
        workspace.navigate(to: .remote)
        XCTAssertTrue(remote === workspace.pageViews[.remote])
    }

    func testSidebarSpacingAndPageBoundsAcrossWindowSizes() {
        for size in [NSSize(width: 1080, height: 700), NSSize(width: 1180, height: 780), NSSize(width: 1337, height: 941), NSSize(width: 1600, height: 960)] {
            let workspace = makeWorkspace(width: size.width, height: size.height)
            let buttons = WorkspacePage.allCases.map { workspace.navigationButtons[$0]! }
            for (index, button) in buttons.enumerated() {
                XCTAssertEqual(button.frame.height, 40, accuracy: 0.5)
                XCTAssertEqual(button.frame.width, 184, accuracy: 0.5)
                XCTAssertFalse(button.hasAmbiguousLayout)
                if index > 0 { XCTAssertEqual(buttons[index - 1].frame.minY - button.frame.maxY, 6, accuracy: 0.5) }
            }
            for page in WorkspacePage.allCases {
                workspace.navigate(to: page)
                workspace.layoutSubtreeIfNeeded()
                let content = workspace.pageViews[page]!
                XCTAssertEqual(content.frame.width, min(size.width - 217, 1120), accuracy: 0.5)
                XCTAssertEqual(content.frame.height, size.height, accuracy: 0.5)
                XCTAssertFalse(content.hasAmbiguousLayout)
            }
        }
    }

    func testLargeDevicePhotosStayInSeparateColumns() throws {
        let workspace = makeWorkspace(width: 1337, height: 941)
        let overview = try XCTUnwrap(workspace.pageViews[.overview])
        let items = overview.subviews.flatMap(\.subviews).compactMap { $0 as? WorkspaceDeviceView }
        XCTAssertEqual(items.count, 2)
        for (index, item) in items.enumerated() {
            let photo = try XCTUnwrap(item.subviews.first as? NSImageView)
            photo.image = NSImage(size: index == 0 ? NSSize(width: 400, height: 1600) : NSSize(width: 2400, height: 1800))
        }
        workspace.layoutSubtreeIfNeeded()
        let left = try XCTUnwrap(items.first)
        let right = try XCTUnwrap(items.last)
        XCTAssertGreaterThan(left.frame.width, 480)
        XCTAssertEqual(left.frame.width, right.frame.width, accuracy: 0.5)
        XCTAssertEqual(right.frame.minX - left.frame.maxX, 16, accuracy: 0.5)
        XCTAssertTrue(left.hitTest(NSPoint(x: left.frame.midX, y: left.frame.midY)) === left)
    }

    func testCategoryChangesPreserveEdits() {
        let field = NSTextField(string: "420")
        let view = SettingsCategoryView(categories: [
            ("Touch", [SettingsForm.row(title: "Speed", control: field)]),
            ("TV", [SettingsForm.row(title: "CEC", control: NSTextField(labelWithString: "Auto"))])
        ])
        field.stringValue = "500"
        view.tabs.selectedSegment = 1
        view.selectionChanged()
        XCTAssertTrue(view.pages[0].isHidden)
        XCTAssertFalse(view.pages[1].isHidden)
        view.tabs.selectedSegment = 0
        view.selectionChanged()
        XCTAssertEqual(field.stringValue, "500")
    }

    func testServiceActionsAndLogState() {
        let workspace = makeWorkspace()
        var started = false
        var stopped = false
        workspace.onStart = { started = true }
        workspace.onStop = { stopped = true }
        workspace.updateService(running: false, permissionsGranted: true)
        XCTAssertEqual(workspace.serviceSwitch.state, .off)
        workspace.serviceSwitch.state = .on
        workspace.serviceSwitch.sendAction(workspace.serviceSwitch.action, to: workspace.serviceSwitch.target)
        XCTAssertTrue(started)
        XCTAssertFalse(stopped)
        workspace.updateService(running: true, permissionsGranted: true)
        XCTAssertEqual(workspace.serviceSwitch.state, .on)
        workspace.serviceSwitch.state = .off
        workspace.serviceSwitch.sendAction(workspace.serviceSwitch.action, to: workspace.serviceSwitch.target)
        XCTAssertTrue(stopped)
        workspace.appendLog("Listening to HID device: Siri Remote")
        workspace.navigate(to: .console)
        XCTAssertTrue(workspace.logView.string.contains("Siri Remote"))
        XCTAssertFalse(workspace.logView.isEditable)
    }

    func testOverviewMappingTableReflectsSavedGesturesAndFitsSmallWindow() throws {
        let workspace = makeWorkspace(width: 1080, height: 700)
        var config = AppConfig.fallback
        config.mappings["12:205:16=1"] = Action(type: "none")
        config.mappings["12:205=1.long"] = Action(type: "tvNetworkInputToggle")
        config.mappings["12:48=1.double"] = Action(type: "localAudioAndTVPower")
        config.mappings["12:128=1.long"] = Action(type: "mouseClick", button: "right")
        workspace.updateConfiguration(config)
        workspace.layoutSubtreeIfNeeded()
        func labels(in view: NSView) -> [NSTextField] {
            (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap { labels(in: $0) }
        }
        let overview = try XCTUnwrap(workspace.pageViews[.overview])
        let fields = labels(in: overview)
        for title in ["播放 / 暂停", "HDMI1 / HDMI2 切换", "本机声音 + 电视电源", "鼠标右键"] {
            let field = try XCTUnwrap(fields.first { $0.stringValue == title })
            XCTAssertGreaterThanOrEqual(field.frame.width + 1, field.intrinsicContentSize.width)
            XCTAssertTrue(overview.bounds.contains(field.convert(field.bounds, to: overview)))
        }
        let devices = overview.subviews.flatMap(\.subviews).compactMap { $0 as? WorkspaceDeviceView }
        XCTAssertEqual(devices.count, 2)
        XCTAssertEqual(devices.first?.frame.size, devices.last?.frame.size)
    }

    func testOverviewUsesActualActionInsteadOfHardcodedReturn() {
        XCTAssertEqual(MapperWorkspace.actionLabel(Action(type: "mouseClick", button: "right")), "鼠标右键")
        XCTAssertEqual(MapperWorkspace.actionLabel(Action(type: "toggleTouchMouse")), "触摸板开关")
        XCTAssertEqual(MapperWorkspace.actionLabel(Action(type: "keyCombo", key: "w", modifiers: ["command"])), "Command + W")
        XCTAssertEqual(MapperWorkspace.actionLabel(Action(type: "localAudioAndTVPower")), "本机声音 + 电视电源")
    }

    func testDeviceInspectorReceivesConfigurationBeforeSettingsAreBuilt() {
        let workspace = MapperWorkspace(frame: NSRect(x: 0, y: 0, width: 1080, height: 700))
        var config = AppConfig.fallback
        config.touchMouse = TouchMouseConfig(fullSwipePixels: 420)
        workspace.updateConfiguration(config)
        workspace.installSettings(remote: [("Keys", [])], controller: [("Sticks", [])])
        func labels(in view: NSView) -> [String] {
            (view as? NSTextField).map { [$0.stringValue] } ?? view.subviews.flatMap { labels(in: $0) }
        }
        XCTAssertTrue(labels(in: workspace.pageViews[.remote]!).contains("指针 420 px\n滚动 \(config.wheelStep) 行"))
        workspace.appendLog("Listening to HID device: Siri Remote")
        XCTAssertTrue(labels(in: workspace.pageViews[.remote]!).contains("HID 已连接"))
    }
}
