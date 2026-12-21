import AppKit
import SwiftUI
import MacBrightnessKit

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

@MainActor
struct HUDView: View {
    let model: HUDModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 20)
            GeometryReader { geometry in
                let width = geometry.size.width
                let zeroX = width * Brightness.zeroPosition
                let fillX = width * Brightness.normalizedPosition(for: model.level)
                ZStack(alignment: .leading) {
                    ZStack(alignment: .leading) {
                        Capsule().fill(.primary.opacity(0.18))
                        // Sub-zero segment (software dimming): softer fill up to 0 % or the current level.
                        Rectangle()
                            .fill(.primary.opacity(model.level < 0 ? 0.55 : 0.35))
                            .frame(width: max(6, min(fillX, zeroX)))
                        // Hardware DDC segment (0...100 %): full primary fill from 0 % upward.
                        if model.level > 0 {
                            Rectangle()
                                .fill(.primary)
                                .frame(width: max(0, fillX - zeroX))
                                .offset(x: zeroX)
                        }
                    }
                    .frame(height: 6)
                    .clipShape(Capsule())
                    // Subtle mark where hardware 0 % meets software dimming.
                    Rectangle()
                        .fill(.primary.opacity(0.5))
                        .frame(width: 1, height: 10)
                        .offset(x: zeroX - 0.5)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 10)
            Text(Brightness.formatNumber(model.level))
                .font(.system(size: 13, weight: .medium)).monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(maxHeight: .infinity)
    }

    private var iconName: String {
        if model.level < 0 { return "moon.fill" }
        return model.level < 0.34 ? "sun.min.fill" : "sun.max.fill"
    }
}
