import AppKit
import XCTest
@testable import ATVRemoteMapper

final class SettingsFormTests: XCTestCase {
    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }

    private func host(_ view: NSView, width: CGFloat, height: CGFloat = 480) -> NSView {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        root.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: root.topAnchor),
            view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor)
        ])
        root.layoutSubtreeIfNeeded()
        return root
    }

    func testRowsUseFullWidthAndStableControlColumn() {
        for width: CGFloat in [580, 760, 960] {
            let popup = NSPopUpButton()
            popup.addItem(withTitle: "Mouse Back")
            let binding = ValueSlider(420, range: 50...3000, label: "Pointer")
            let number = NSTextField(string: "420")
            let rows = [SettingsForm.row(title: "Back", control: popup),
                        SettingsForm.row(title: "Pointer speed", control: binding),
                        SettingsForm.row(title: "Sensitivity", control: number)]
            let section = SettingsForm.section(title: "Settings", rows: rows)
            let root = host(section, width: width)
            defer { withExtendedLifetime(root) {} }
            for row in rows {
                XCTAssertEqual(row.frame.width, width - 32, accuracy: 0.5)
                XCTAssertEqual(row.frame.height, SettingsForm.rowHeight, accuracy: 0.5)
                let label = row.subviews[0]
                let slot = row.subviews[1]
                let labelAlignment = label.alignmentRect(forFrame: label.frame)
                XCTAssertEqual(labelAlignment.minX, 0, accuracy: 0.5)
                XCTAssertEqual(slot.frame.minX, row.frame.width - SettingsForm.controlWidth, accuracy: 0.5)
                XCTAssertLessThanOrEqual(labelAlignment.maxX + 24, slot.frame.minX + 0.5)
                XCTAssertFalse(row.hasAmbiguousLayout)
            }
            XCTAssertEqual(popup.frame.width, SettingsForm.controlWidth, accuracy: 0.5)
            XCTAssertEqual(binding.frame.width, SettingsForm.controlWidth, accuracy: 0.5)
            XCTAssertEqual(number.frame.width, 112, accuracy: 0.5)
        }
    }

    func testDirectionalFieldsHaveEqualColumns() {
        let short = NSTextField(string: "up")
        let long = NSTextField(string: "b")
        let columns = SettingsForm.columns([short, long])
        let row = SettingsForm.row(title: "Up", control: columns)
        let root = host(row, width: 580)
        defer { withExtendedLifetime(root) {} }
        XCTAssertEqual(short.frame.width, 134, accuracy: 0.5)
        XCTAssertEqual(long.frame.width, short.frame.width, accuracy: 0.5)
        XCTAssertEqual(long.frame.minX - short.frame.maxX, 12, accuracy: 0.5)
    }

    func testScrollDocumentFitsContentWithoutArtificialHeight() {
        let rows = (0..<4).map { SettingsForm.row(title: "Key \($0)", control: NSTextField(string: "return")) }
        let section = SettingsForm.section(title: "Actions", rows: rows)
        let scroll = SettingsForm.scrollView(sections: [section])
        let root = host(scroll, width: 640)
        scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor).isActive = true
        root.layoutSubtreeIfNeeded()
        guard let document = scroll.documentView else { return XCTFail("Missing document") }
        XCTAssertTrue(document.isFlipped)
        XCTAssertFalse(scroll.hasHorizontalScroller)
        XCTAssertGreaterThan(document.frame.height, 200)
        XCTAssertLessThan(document.frame.height, 400)
        XCTAssertEqual(document.frame.width, scroll.contentView.bounds.width, accuracy: 0.5)
        XCTAssertEqual(section.frame.width, document.frame.width - 12, accuracy: 0.5)
        XCTAssertFalse(document.hasAmbiguousLayout)
    }
}
