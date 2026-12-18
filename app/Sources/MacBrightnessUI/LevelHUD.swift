import AppKit
import SwiftUI

/// The brightness level, shown for a moment near the top right of the display it belongs to, where
/// macOS shows its own.
@MainActor
final class LevelHUD {
    private var panel: NSPanel?
    private var hide: Task<Void, Never>?
    private let model = HUDModel()

    func show(level: Double, on screen: NSScreen) {
        model.level = level
        let panel = panel ?? makePanel()
        self.panel = panel
        let size = NSSize(width: 240, height: 44)
        let frame = screen.visibleFrame
        panel.setFrame(NSRect(x: frame.maxX - size.width - 12, y: frame.maxY - size.height - 12,
                              width: size.width, height: size.height), display: false)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        hide?.cancel()
        hide = Task { [weak panel] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, let panel else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.3
                panel.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated { if panel.alphaValue == 0 { panel.orderOut(nil) } }
            })
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 22
        effect.layer?.masksToBounds = true
        let host = NSHostingView(rootView: HUDView(model: model))
        host.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            host.topAnchor.constraint(equalTo: effect.topAnchor),
            host.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        panel.contentView = effect
        return panel
    }
}

@MainActor
@Observable
final class HUDModel {
    var level = 0.0
}

struct HUDView: View {
    let model: HUDModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: model.level < 0.34 ? "sun.min.fill" : "sun.max.fill")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 20)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.18))
                    Capsule().fill(.primary).frame(width: max(6, geometry.size.width * model.level))
                }
            }
            .frame(height: 6)
            Text("\(Int((model.level * 100).rounded()))")
                .font(.system(size: 13, weight: .medium)).monospacedDigit()
                .frame(width: 28, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(maxHeight: .infinity)
    }
}
