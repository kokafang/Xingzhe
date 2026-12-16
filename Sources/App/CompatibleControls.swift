import AppKit

private protocol ToggleState: AnyObject {
    var state: NSControl.StateValue { get set }
}

@available(macOS 10.15, *)
extension NSSwitch: ToggleState {}
extension NSButton: ToggleState {}

// Keep the native control's intrinsic size, keyboard handling and accessibility
// role even on systems where the menu has to use a checkbox.
final class AwakeSwitch: NSView {
    private let control: NSControl & ToggleState

    override init(frame frameRect: NSRect) {
        if #available(macOS 10.15, *) {
            control = NSSwitch()
        } else {
            control = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        }
        super.init(frame: frameRect)
        control.translatesAutoresizingMaskIntoConstraints = false
        addSubview(control)
        NSLayoutConstraint.activate([
            control.centerXAnchor.constraint(equalTo: centerXAnchor),
            control.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { return nil }

    var target: AnyObject? {
        get { control.target }
        set { control.target = newValue }
    }
    var action: Selector? {
        get { control.action }
        set { control.action = newValue }
    }
    var state: NSControl.StateValue {
        get { control.state }
        set { control.state = newValue }
    }
    var isEnabled: Bool {
        get { control.isEnabled }
        set { control.isEnabled = newValue }
    }
    override var toolTip: String? {
        didSet { control.toolTip = toolTip }
    }
    override func setAccessibilityLabel(_ label: String?) {
        control.setAccessibilityLabel(label)
    }
}

func awakeStatusImage(enabled: Bool) -> NSImage? {
    let description = enabled ? "醒着：已开启" : "醒着：已关闭"
    if #available(macOS 11, *),
       let symbol = NSImage(systemSymbolName: enabled ? "sun.max.fill" : "moon.zzz",
                            accessibilityDescription: description) {
        return symbol
    }

    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
        NSColor.black.set()
        let path = NSBezierPath()
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        if enabled {
            NSBezierPath(ovalIn: NSRect(x: 5, y: 5, width: 8, height: 8)).fill()
            for index in 0..<8 {
                let angle = CGFloat(index) * .pi / 4
                let x = cos(angle), y = sin(angle)
                path.move(to: NSPoint(x: 9 + 6 * x, y: 9 + 6 * y))
                path.line(to: NSPoint(x: 9 + 8 * x, y: 9 + 8 * y))
            }
        } else {
            path.move(to: NSPoint(x: 7, y: 16))
            path.curve(to: NSPoint(x: 16, y: 6), controlPoint1: NSPoint(x: 4, y: 9),
                       controlPoint2: NSPoint(x: 10, y: 4))
            path.curve(to: NSPoint(x: 7, y: 16), controlPoint1: NSPoint(x: 10, y: -5),
                       controlPoint2: NSPoint(x: -6, y: 6))
            path.close()
            path.move(to: NSPoint(x: 11, y: 15))
            path.line(to: NSPoint(x: 15, y: 15))
            path.line(to: NSPoint(x: 11, y: 10))
            path.line(to: NSPoint(x: 15, y: 10))
        }
        path.stroke()
        return true
    }
    image.isTemplate = true
    image.accessibilityDescription = description
    return image
}
