import AppKit
import ServiceManagement
import SwiftUI
import MacBrightnessKit
import MacBrightnessUI

@main
@MainActor
struct MacBrightnessApp: App {
    @State private var model: AppModel

    init() {
        let args = CommandLine.arguments
        // `MacBrightness.app/Contents/MacOS/MacBrightness --list`: each external display and its
        // brightness over DDC.
        if args.contains("--list") {
            let brightness = Brightness()
            let monitors = brightness.refresh(names: Self.screenNames())
            if monitors.isEmpty { print("no external display") }
            for monitor in monitors {
                print("\(monitor.id) \(monitor.name): " + (brightness.level(of: monitor.id).map { "brightness \(Int(($0 * 100).rounded())) %" } ?? "no DDC answer"))
            }
            Log.flush()
            exit(0)
        }
        // `--set 60`: every external display that answers DDC to 60 %.
        if let i = args.firstIndex(of: "--set") {
            guard i + 1 < args.count, let percent = Double(args[i + 1]), (0...100).contains(percent) else {
                print("usage: MacBrightness --set <0-100>")
                exit(2)
            }
            let brightness = Brightness()
            for monitor in brightness.refresh(names: Self.screenNames()) where monitor.hasDDC {
                brightness.set(monitor.id, to: percent / 100)
            }
            while brightness.isBusy { usleep(20_000) }
            Log.flush()
            exit(0)
        }
        if args.contains("--login-item-status") {
            let names: [SMAppService.Status: String] = [
                .enabled: "enabled", .notRegistered: "not registered",
                .requiresApproval: "requires approval in System Settings › Login Items", .notFound: "not found",
            ]
            print("open at login: \(names[SMAppService.mainApp.status] ?? "unknown")")
            exit(0)
        }
        if args.contains("--remove-login-item") {
            try? SMAppService.mainApp.unregister()
            exit(0)
        }
        // One copy at a time: two would send the monitor conflicting levels.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != getpid() }) {
            print("MacBrightness is already running")
            exit(0)
        }
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: "sun.max")
        }
        .menuBarExtraStyle(.window)
    }

    private static func screenNames() -> [CGDirectDisplayID: String] {
        var names: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            if let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value {
                names[id] = screen.localizedName
            }
        }
        return names
    }
}
