import AppKit
import SwiftUI

/// The real icons of the apps using sound, kept small and looked up once each.
@MainActor
enum AppIcon {
    private static var byKey: [String: NSImage?] = [:]
    /// The history remembers apps by name only, so each icon is filed under that too.
    private static var byName: [String: NSImage] = [:]

    static func image(for client: ClientInfo) -> NSImage? {
        guard client.isNotable else { return nil }
        let key = AudioSystem.appIdentity(pid: client.pid, bundleID: client.bundleID).key
        if let known = byKey[key] { return known }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: key)
        let small = url.map { shrink(NSWorkspace.shared.icon(forFile: $0.path)) }
        byKey[key] = .some(small)
        if let small { byName[client.name] = small }
        return small
    }

    static func image(named name: String) -> NSImage? { byName[name] }

    /// An app's icon file holds a picture for every size up to 1024; this keeps one of 64 pixels.
    private static func shrink(_ icon: NSImage) -> NSImage {
        let side = 64
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return icon }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: NSSize(width: side / 2, height: side / 2))
        out.addRepresentation(rep)
        return out
    }
}
