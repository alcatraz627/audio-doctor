import AppKit
import ClaudeMacKit
import Combine
import SwiftUI

/// Owns the menu-bar icon and its two surfaces: the hover card and the
/// click panel. Hovering shows the card after a short delay; clicking
/// opens the panel (and hides the card).
@MainActor
final class StatusController: NSObject {
    private let model: DoctorModel
    private let tester: AudioTester
    /// Meters for the panel; they run only while the panel is open.
    private let levels: LevelMonitor
    private let openDoctor: () -> Void
    private let openSettings: () -> Void
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menuPanel = HangingPanel(interactive: true)
    private let hoverPanel = HangingPanel(interactive: false)
    private lazy var outside = OutsideClick(icon: statusItem) { [weak self] in
        MainActor.assumeIsolated { self?.closeMenu() }
    }
    private var hoverWork: DispatchWorkItem?
    private var subscription: AnyCancellable?
    private var lastIconKey = ""

    init(model: DoctorModel, tester: AudioTester, openSettings: @escaping () -> Void, openDoctor: @escaping () -> Void) {
        self.model = model
        self.tester = tester
        self.levels = LevelMonitor(model: model)
        self.openDoctor = openDoctor
        self.openSettings = openSettings
        super.init()
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(clicked)
        button.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                              owner: self, userInfo: nil))
        menuPanel.onCancel = { [weak self] in self?.closeMenu() }
        // A display change can strand an open panel on the wrong screen; close it and re-anchor next time.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.closeMenu()
                self?.hideHover()
            }
        }
        subscription = model.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateIcon() }
        updateIcon()
    }

    // MARK: Icon

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        let worst = Diagnosis.worst(model.findings)
        let badge: NSColor? = worst == .bad ? .systemRed : worst == .warn ? .systemOrange : nil
        let key = "\(badge?.description ?? "-")|\(model.isHealing)"
        if key != lastIconKey {
            lastIconKey = key
            button.image = IconArt.menuBarImage(badge: badge, dimmed: !model.isHealing)
        }
        button.toolTip = nil   // the hover card replaces the tooltip
        // Without a label VoiceOver names the icon "status menu", not the app.
        button.setAccessibilityLabel(model.isHealing ? "Audio Doctor, auto-heal on" : "Audio Doctor, auto-heal off")
    }

    // MARK: Hover card

    // The names are spelled out because macOS calls these two and Swift would export others.
    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) {
        guard !menuPanel.isVisible else { return }
        hoverWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.showHover() } }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    @objc(mouseExited:) func mouseExited(with event: NSEvent) {
        hoverWork?.cancel()
        hideHover()
    }

    private func showHover() {
        guard !menuPanel.isVisible, let button = statusItem.button else { return }
        model.refresh()
        // A fresh host each time, so the card's animations only run while it's on screen.
        hoverPanel.contentView = NSHostingView(rootView: Scaled { [model] in HoverCard(model: model) })
        hoverPanel.hang(below: button)
        hoverPanel.alphaValue = 0
        hoverPanel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; hoverPanel.animator().alphaValue = 1 }
    }

    private func hideHover() {
        guard hoverPanel.isVisible else { return }
        hoverPanel.orderOut(nil)
        hoverPanel.contentView = nil
    }

    // MARK: Click panel

    @objc private func clicked() {
        hoverWork?.cancel()
        hideHover()
        if menuPanel.isVisible { closeMenu() } else if !outside.justClosed { openMenu() }
    }

    private func openMenu() {
        guard let button = statusItem.button else { return }
        model.refresh()
        levels.start()
        let room = Self.room(below: button)
        let view = Scaled { [model, tester, levels, weak self] in
            MenuView(model: model, tester: tester, levels: levels, room: room, openSettings: {
                self?.closeMenu()
                self?.openSettings()
            }, openDoctor: {
                self?.closeMenu()
                self?.openDoctor()
            })
        }
        .background(VisualEffect(material: .popover, cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke))
        .background(SettingsKit.FirstFocus().frame(width: 0, height: 0).accessibilityHidden(true))
        // The window follows the controller's preferred size, so the panel grows
        // and shrinks with its content (downward: its top edge stays put).
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        menuPanel.contentViewController = host
        menuPanel.hang(below: button)
        menuPanel.makeKeyAndOrderFront(nil)
        button.highlight(true)
        outside.start()
    }

    /// From just under the icon to the foot of its screen, less the gap the panel hangs by.
    private static func room(below icon: NSView) -> CGFloat? {
        guard let bar = icon.window, let screen = bar.screen ?? NSScreen.main else { return nil }
        return bar.convertToScreen(icon.convert(icon.bounds, to: nil)).minY - screen.visibleFrame.minY - 12
    }

    func closeMenu() {
        outside.stop()
        menuPanel.orderOut(nil)
        menuPanel.contentViewController = nil
        levels.stop()
        statusItem.button?.highlight(false)
    }
}
