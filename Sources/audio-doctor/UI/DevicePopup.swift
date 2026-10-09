import AppKit

/// The native drop-down for picking a device, shown under the mouse.
///
/// SwiftUI's Menu pads itself unpredictably inside a compact row, so this
/// builds a plain NSMenu: real checkmarks, your list order, and plain words
/// for pinned and unlisted devices.
@MainActor
enum DevicePopup {
    static func show(model: DoctorModel, direction: Direction) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let current = model.snapshot.current(direction)
        let devices = model.menuDevices(direction)
        if devices.isEmpty {
            menu.addItem(disabled("No \(direction.rawValue) devices connected"))
        }
        for dev in devices {
            let item = ClosureItem(title: dev.name) { model.choose(dev) }
            item.state = dev.id == current?.id ? .on : .off
            var notes: [String] = []
            if dev.id != current?.id { notes.append(model.pickOutcome(dev)) }
            if model.overrides[direction]?.matches(dev) == true { notes.append("pinned") }
            if model.settings.rank(of: dev) == nil { notes.append("not on your list") }
            if model.isHidden(dev) { notes.append("hidden") }
            if dev.direction == .input, dev.transport.isBluetooth { notes.append("call quality") }
            if !notes.isEmpty {
                let s = NSMutableAttributedString(string: dev.name)
                s.append(NSAttributedString(string: "  " + notes.joined(separator: " · "),
                                            attributes: [.foregroundColor: NSColor.secondaryLabelColor,
                                                         .font: NSFont.systemFont(ofSize: 11)]))
                item.attributedTitle = s
            }
            menu.addItem(item)
        }
        menu.addItem(.separator())
        if model.overrides[direction] != nil {
            menu.addItem(ClosureItem(title: "Back to automatic") { model.clearOverride(direction) })
        } else {
            menu.addItem(disabled(model.isHealing ? "Automatic: following your list" : "Auto-heal is off"))
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private static func disabled(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }
}

/// A menu item that runs a closure, so menus can be built inline.
final class ClosureItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { handler() }
}
