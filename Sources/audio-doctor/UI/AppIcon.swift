import AppKit
import SwiftUI

/// The real icons of the apps using sound, kept small and looked up once each.
@MainActor
enum AppIcon {
    private static var byKey: [String: NSImage?] = [:]
    /// The history keeps apps by name only, so this says which app each name was.
    private static var keys: [String: String] = [:]

    /// Note an app while it is using sound. Its icon is only read if a screen asks for it.
    @discardableResult
    static func remember(_ client: ClientInfo) -> String {
        if let known = keys[client.name] { return known }
        let key = AudioSystem.appIdentity(pid: client.pid, bundleID: client.bundleID).key
        keys[client.name] = key
        return key
    }

    static func image(for client: ClientInfo) -> NSImage? { client.isNotable ? image(key: remember(client)) : nil }
    static func image(named name: String) -> NSImage? { keys[name].flatMap(image(key:)) }

    private static func image(key: String) -> NSImage? {
        if let known = byKey[key] { return known }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: key)
        let small = url.map { shrink(NSWorkspace.shared.icon(forFile: $0.path)) }
        byKey[key] = .some(small)
        return small
    }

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
