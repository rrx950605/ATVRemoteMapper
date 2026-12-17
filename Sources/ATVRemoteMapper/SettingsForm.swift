import AppKit

final class SettingsDocumentView: NSView {
    override var isFlipped: Bool { true }
}

enum SettingsForm {
    static let controlWidth: CGFloat = 280
    static let rowHeight: CGFloat = 46

    static func separator() -> NSBox {
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return line
    }

    static func row(title: String, control: NSView, wideField: Bool = false) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .regular)
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 2
        label.translatesAutoresizingMaskIntoConstraints = false
        let slot = NSView()
        slot.translatesAutoresizingMaskIntoConstraints = false
        control.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(label)
        row.addSubview(slot)
        slot.addSubview(control)
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: rowHeight),
            label.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: slot.leadingAnchor, constant: -24),
            label.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            slot.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            slot.widthAnchor.constraint(equalToConstant: controlWidth),
            slot.topAnchor.constraint(equalTo: row.topAnchor),
            slot.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            control.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
            control.trailingAnchor.constraint(equalTo: slot.trailingAnchor)
        ])
        if let field = control as? NSTextField, field.isEditable, !wideField {
            control.widthAnchor.constraint(equalToConstant: 112).isActive = true
        } else if !(control is NSSwitch) {
            control.leadingAnchor.constraint(equalTo: slot.leadingAnchor).isActive = true
        }
        if let field = control as? NSTextField, !field.isEditable { field.alignment = .right }
        if control is NSControl { control.setAccessibilityLabel(title) }
        return row
    }

    static func section(title: String, rows: [NSView]) -> NSView {
        let section = NSView()
        section.translatesAutoresizingMaskIntoConstraints = false
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        heading.translatesAutoresizingMaskIntoConstraints = false
        var content: [NSView] = []
        for (index, row) in rows.enumerated() {
            if index > 0 { content.append(separator()) }
            content.append(row)
        }
        let stack = NSStackView(views: content)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        section.addSubview(heading)
        let group = NSBox()
        group.boxType = .custom
        group.contentViewMargins = .zero
        group.cornerRadius = 8
        group.fillColor = .controlBackgroundColor.withAlphaComponent(0.56)
        group.borderColor = .labelColor.withAlphaComponent(0.09)
        group.borderWidth = 0.5
        group.translatesAutoresizingMaskIntoConstraints = false
        section.addSubview(group)
        group.contentView?.addSubview(stack)
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: section.topAnchor),
            heading.leadingAnchor.constraint(equalTo: section.leadingAnchor),
            heading.trailingAnchor.constraint(equalTo: section.trailingAnchor),
            group.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 10),
            group.leadingAnchor.constraint(equalTo: section.leadingAnchor),
            group.trailingAnchor.constraint(equalTo: section.trailingAnchor),
            group.bottomAnchor.constraint(equalTo: section.bottomAnchor),
            stack.topAnchor.constraint(equalTo: group.topAnchor, constant: 4),
            stack.leadingAnchor.constraint(equalTo: group.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: group.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: group.bottomAnchor, constant: -4)
        ])
        for view in content { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return section
    }

    static func columns(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fillEqually
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    static func scrollView(sections: [NSView], spacing: CGFloat = 23) -> NSScrollView {
        let stack = NSStackView(views: sections)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        let document = SettingsDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        let scroll = NSScrollView()
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24)
        ])
        for section in sections { section.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return scroll
    }
}

final class ValueSlider: NSView, NSTextFieldDelegate {
    private let slider = NSSlider()
    private let field = NSTextField()
    private(set) var doubleValue: Double
    var onChange: (() -> Void)?

    init(_ value: Double, range: ClosedRange<Double>, label: String) {
        doubleValue = value
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        slider.minValue = range.lowerBound
        slider.maxValue = max(range.upperBound, value)
        slider.doubleValue = value
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(moved)
        field.bezelStyle = .roundedBezel
        field.alignment = .center
        field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        field.stringValue = String(format: "%g", value)
        field.delegate = self
        for control in [slider, field] {
            control.setAccessibilityLabel(label)
            control.translatesAutoresizingMaskIntoConstraints = false
            addSubview(control)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),
            slider.leadingAnchor.constraint(equalTo: leadingAnchor),
            slider.trailingAnchor.constraint(equalTo: field.leadingAnchor, constant: -14),
            slider.centerYAnchor.constraint(equalTo: centerYAnchor),
            field.widthAnchor.constraint(equalToConstant: 66),
            field.trailingAnchor.constraint(equalTo: trailingAnchor),
            field.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func moved() {
        doubleValue = slider.doubleValue.rounded()
        field.stringValue = String(format: "%g", doubleValue)
        onChange?()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if let value = Double(field.stringValue), value.isFinite {
            slider.doubleValue = value
            moved()
        } else {
            field.stringValue = String(format: "%g", doubleValue)
        }
    }
}
