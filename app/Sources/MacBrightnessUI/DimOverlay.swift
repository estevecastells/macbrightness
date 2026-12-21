import AppKit
import CoreGraphics
import MacBrightnessKit

/// Per-monitor software dimming below hardware DDC 0 %: a click-through black window over each
/// dimmed display. Normal compositing of black at opacity `a` gives `out = in × (1 − a)`, an exact
/// brightness multiply for every app and colour space, and works on Apple M5 Macs where macOS
/// ignores gamma tables.
@MainActor
final class DimOverlay {
    private var windows: [CGDirectDisplayID: OverlayWindow] = [:]
    private var opacities: [CGDirectDisplayID: Double] = [:]
    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }
    }

    /// Set the dimming overlay opacity for one display (`0` removes the window).
    func set(_ display: CGDirectDisplayID, opacity: Double) {
        let clamped = min(-Brightness.minLevel, max(0, opacity))
        if clamped <= 0 {
            opacities.removeValue(forKey: display)
            removeWindow(for: display)
            return
        }
        opacities[display] = clamped
        guard let screen = Self.screen(for: display) else {
            removeWindow(for: display)
            return
        }
        if let window = windows[display] {
            if window.frame != screen.frame { window.setFrame(screen.frame, display: false) }
            window.alphaValue = clamped
            window.orderFrontRegardless()
        } else {
            let window = OverlayWindow(screen: screen)
            window.alphaValue = clamped
            window.orderFrontRegardless()
            windows[display] = window
        }
    }

    /// Sync all overlays against the current display levels, tearing down windows for displays
    /// that disconnected or returned to ≥ 0 %.
    func sync(levels: [CGDirectDisplayID: Double]) {
        let desired = levels.compactMapValues { level -> Double? in
            let opacity = Brightness.dimOpacity(for: level)
            return opacity > 0 ? opacity : nil
        }
        for display in Set(opacities.keys).union(windows.keys) where desired[display] == nil {
            opacities.removeValue(forKey: display)
            removeWindow(for: display)
        }
        for (display, opacity) in desired {
            set(display, opacity: opacity)
        }
    }

    private func reposition() {
        for (display, opacity) in opacities {
            set(display, opacity: opacity)
        }
        let activeIDs = Set(NSScreen.screens.compactMap(\.displayID))
        for display in Array(windows.keys) where !activeIDs.contains(display) {
            removeWindow(for: display)
        }
    }

    private func removeWindow(for display: CGDirectDisplayID) {
        if let window = windows.removeValue(forKey: display) {
            window.orderOut(nil)
        }
    }

    private static func screen(for display: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { $0.displayID == display }
    }
}

private final class OverlayWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        isOpaque = false
        backgroundColor = .black
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        // Above everything, menu bar and Dock included, so the whole display dims evenly.
        level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        // Keep screenshots and screen sharing at normal brightness.
        sharingType = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
