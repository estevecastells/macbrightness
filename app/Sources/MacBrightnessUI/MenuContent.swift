import CoreGraphics
import SwiftUI
import MacBrightnessKit

public struct MenuContent: View {
    let model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.monitors.isEmpty {
                Label(model.scanning ? "Looking for displays…" : "No external display", systemImage: "display")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.monitors) { monitor in
                MonitorRow(model: model, monitor: monitor)
            }
            Divider()
            KeysRow(model: model)
            if let error = model.actionError {
                Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            UpdateRow(updates: model.updates)
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Toggle("Open at login", isOn: Binding(get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }))
                        .toggleStyle(.checkbox)
                    if model.loginItemNeedsApproval {
                        Button("Approve…") { model.openLoginItemSettings() }
                            .buttonStyle(.link)
                            .font(.caption)
                            .help("macOS needs you to allow MacBrightness in Login Items")
                    }
                }
                AutoUpdateToggle(updates: model.updates)
            }
            .font(.callout)
            HStack {
                Button("Log") { model.openLog() }
                Spacer()
                Button("Check for Updates") { Task { await model.updates.check(userInitiated: true) } }
                    .disabled(model.updates.state == .checking)
                Spacer()
                Link("GitHub", destination: URL(string: "https://github.com/\(UpdateConfig.repo)")!)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .font(.callout)
        }
        .padding(14)
        .frame(width: 300)
        .onAppear { model.panelOpened() }
    }
}

// MARK: - A monitor

@MainActor
private struct MonitorRow: View {
    let model: AppModel
    let monitor: Monitor

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(monitor.name).font(.callout.weight(.medium))
                Spacer()
                if let level = model.levels[monitor.id] {
                    Text(Brightness.formatPercent(level)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if monitor.hasDDC {
                HStack(spacing: 8) {
                    Image(systemName: "sun.min").foregroundStyle(.secondary)
                    Slider(value: Binding(get: { model.levels[monitor.id] ?? 0 }, set: { model.setLevel(monitor.id, $0) }),
                           in: Brightness.minLevel...Brightness.maxLevel)
                        .background {
                            GeometryReader { geometry in
                                // Subtle tick where hardware DDC 0 % meets software dimming.
                                let thumbInset: CGFloat = 10
                                let trackWidth = max(0, geometry.size.width - thumbInset * 2)
                                Capsule()
                                    .fill(.secondary.opacity(0.45))
                                    .frame(width: 1.5, height: 10)
                                    .position(x: thumbInset + trackWidth * Brightness.zeroPosition, y: geometry.size.height / 2)
                            }
                            .allowsHitTesting(false)
                        }
                    Image(systemName: "sun.max").foregroundStyle(.secondary)
                }
            } else {
                Text("This display doesn't answer DDC. If its own menu has a DDC/CI setting, turn it on; then reopen this menu.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Brightness keys

@MainActor
private struct KeysRow: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Brightness keys", isOn: Binding(get: { model.keysEnabled }, set: { model.setKeysEnabled($0) }))
                .toggleStyle(.checkbox)
                .font(.callout)
                .help("The brightness keys change the display under the pointer. Option-Shift for finer steps")
            if model.keysEnabled && model.keysNeedAccess {
                HStack(alignment: .top) {
                    Text("The keys need Accessibility access: turn on MacBrightness in Privacy & Security → Accessibility.")
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    Button("Open…") { model.openAccessibilitySettings() }.controlSize(.small)
                }
            } else if model.keysEnabled {
                Text("They change the display under the pointer; Option-Shift for finer steps.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Updates

@MainActor
private struct AutoUpdateToggle: View {
    let updates: Updates
    @State private var on = true

    var body: some View {
        Toggle("Install updates automatically", isOn: Binding(get: { on }, set: { on = $0; updates.autoInstall = $0 }))
            .toggleStyle(.checkbox)
            .onAppear { on = updates.autoInstall }
    }
}

@MainActor
private struct UpdateRow: View {
    let updates: Updates

    var body: some View {
        switch updates.state {
        case .idle:
            EmptyView()
        case .checking:
            Label("Checking for updates…", systemImage: "arrow.triangle.2.circlepath").font(.caption).foregroundStyle(.secondary)
        case .upToDate:
            Label("MacBrightness \(Updates.currentVersion) is up to date", systemImage: "checkmark.circle")
                .font(.caption).foregroundStyle(.secondary)
        case let .available(version, notes):
            HStack {
                Label("Version \(version) is available", systemImage: "arrow.down.circle.fill").font(.callout)
                Spacer()
                Link("What's new", destination: notes).font(.caption)
                Button("Update") { Task { await updates.install() } }.controlSize(.small)
            }
        case let .installing(step):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(step).font(.caption).foregroundStyle(.secondary)
            }
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
