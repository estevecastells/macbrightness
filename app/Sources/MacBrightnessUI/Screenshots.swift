import AppKit
import SwiftUI
import MacBrightnessKit

/// Renders the README's picture of the panel from the real view, in light and dark.
@MainActor
public enum Screenshots {
    public static func render(into folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = AppModel(preview: [Monitor(id: 2, name: "LG HDR 4K", hasDDC: true),
                                       Monitor(id: 3, name: "DELL U2720Q", hasDDC: true)],
                             levels: [2: 0.73, 3: -0.30])
        for (name, appearance) in [("panel-light", NSAppearance.Name.aqua), ("panel-dark", .darkAqua)] {
            let host = NSHostingView(rootView: MenuContent(model: model))
            host.appearance = NSAppearance(named: appearance)
            let size = host.fittingSize
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
            effect.material = .menu
            effect.state = .active
            effect.blendingMode = .withinWindow
            host.frame = effect.bounds
            effect.addSubview(host)
            window.contentView = effect
            effect.layoutSubtreeIfNeeded()
            guard let rep = effect.bitmapImageRepForCachingDisplay(in: effect.bounds) else { continue }
            effect.cacheDisplay(in: effect.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
        }
    }
}
