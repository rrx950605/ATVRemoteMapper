import AppKit
import XCTest
@testable import ATVRemoteMapper

final class MappingEditorTests: XCTestCase {
    override func setUp() { super.setUp(); _ = NSApplication.shared }

    func testEditsPreserveOtherGesturesAndDiscardLegacyOnlyWhenEdited() throws {
        var config = AppConfig.fallback
        config.mappings["12:66:17=1"] = Action(type: "key", key: "v")
        config.mappings["12:66=1.long"] = Action(type: "key", key: "h")
        config.mappings["other"] = Action(type: "custom")
        let old = config.mappings
        let draft = BindingDraft(remote: true, config: config)
        let key = try XCTUnwrap(draft.keys.first { $0.title == "上" })
        XCTAssertEqual(draft.value(key,.tap).key,"v")
        let action = Action(type: "keyCombo", key: "w", modifiers: ["option","command"])
        draft.assign(action, to: key, slot: .tap)
        XCTAssertEqual(config.mappings, old)
        draft.revert(key)
        draft.apply(to: &config)
        XCTAssertEqual(config.mappings, old)
        draft.assign(action, to: key, slot: .tap)
        draft.apply(to: &config)
        XCTAssertEqual(config.mappings["12:66=1"],action)
        XCTAssertNil(config.mappings["12:66:17=1"])
        XCTAssertEqual(config.mappings["12:66=1.long"],old["12:66=1.long"])
        XCTAssertEqual(config.mappings["other"],old["other"])
        draft.reload(config)
        XCTAssertEqual(draft.count,0)
        XCTAssertEqual(draft.value(key,.tap),action)
    }

    func testControllerHoldDoesNotOverwriteTapOrOfferUnsupportedActions() throws {
        var config = AppConfig.fallback
        let draft = BindingDraft(remote: false, config: config)
        let key = try XCTUnwrap(draft.keys.first)
        XCTAssertEqual(key.id, "gc:buttonA")
        XCTAssertEqual(draft.value(key,.tap).button, "left")
        let action = Action(type: "scroll", wheel: -1)
        draft.assign(action,to: key,slot: .hold)
        draft.assign(action,to: key,slot: .twice)
        draft.apply(to: &config)
        XCTAssertEqual(config.mappings, ["gc:buttonA.long":action])
        XCTAssertFalse(ActionChoice.choices(for: key, slot: .hold).contains { $0.action.type == "voiceInputHold" })
        XCTAssertEqual(InputKey.remote.filter { $0.title.hasPrefix("音量") }.map(\.slots), [[.twice],[.twice]])
    }

    func testRecordingUsesPhysicalKeyAndSupportedModifiersOnly() {
        XCTAssertEqual(ShortcutRecorder.shortcut(code: 0x09, flags: [.command,.shift,.capsLock]),
                       Action(type: "keyCombo", key: "v", modifiers: ["shift","command"]))
        XCTAssertEqual(ShortcutRecorder.shortcut(code: 0x7e, flags: [.function]), Action(type: "key",key: "up"))
        XCTAssertNil(ShortcutRecorder.shortcut(code: 0xFFFF, flags: []))
    }

    func testAllKeysSelectWithoutLosingEditsAndFitAtMinimumSize() throws {
        let workspace = MapperWorkspace(frame: NSRect(x: 0, y: 0, width: 1080, height: 700))
        NSLayoutConstraint.activate([workspace.widthAnchor.constraint(equalToConstant: 1080),workspace.heightAnchor.constraint(equalToConstant: 700)])
        let remote = MappingEditor(remote: true,config: .fallback)
        let xbox = MappingEditor(remote: false,config: .fallback)
        workspace.installSettings(remote: [("Remote",[remote])],controller: [("Xbox",[xbox])])
        for (page, editor) in [(WorkspacePage.remote,remote),(.controller,xbox)] {
            workspace.navigate(to: page)
            editor.draft.assign(Action(type: "key", key: "p"), to: editor.selected,slot: .tap)
            for key in editor.draft.keys {
                editor.device.onPick?(key)
                workspace.layoutSubtreeIfNeeded()
                XCTAssertEqual(editor.device.selected?.id,key.id)
                XCTAssertGreaterThan(editor.frame.width,450)
                XCTAssertGreaterThan(editor.frame.height,360)
                XCTAssertLessThan(editor.frame.height,520)
                XCTAssertFalse(editor.hasAmbiguousLayout)
                XCTAssertFalse(editor.device.hasAmbiguousLayout)
            }
            XCTAssertEqual(editor.draft.count,1)
        }
    }
}
