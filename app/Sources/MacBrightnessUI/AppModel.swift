import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import Observation
import ServiceManagement
import MacBrightnessKit

@MainActor
@Observable
public final class AppModel {
    /// The external displays and whether each answers DDC.
    public private(set) var monitors: [Monitor] = []
    /// Each monitor's brightness, `Brightness.minLevel...Brightness.maxLevel`.
    public private(set) var levels: [CGDirectDisplayID: Double] = [:]
    public private(set) var scanning = false
    private(set) var keysEnabled: Bool
    /// The brightness keys are on but macOS hasn't given the Accessibility permission they need.
    private(set) var keysNeedAccess = false
    private(set) var openAtLogin = false
    private(set) var loginItemNeedsApproval = false
    private(set) var actionError: String?

    public let updates = Updates()
    private let brightness = Brightness()
    private let keys = BrightnessKeys()
    private let hud = LevelHUD()
    private let overlay: DimOverlay?
    private let isPreview: Bool
    private var observers: [NSObjectProtocol] = []
    private var rescanTask: Task<Void, Never>?
    private var rescanGeneration: UInt64 = 0
    private var accessWatch: Task<Void, Never>?
    /// Directions (`true` = brighter, `false` = darker) whose key down was kept from macOS, so
    /// each matching key up is kept too even if both keys overlap or modifiers change.
    private var keptKeys: Set<Bool> = []

    private static let keysEnabledKey = "brightnessKeys"
    private static let keysPromptedKey = "brightnessKeysPrompted"
    private static let loginItemConfiguredKey = "loginItemConfigured"

    public init() {
        isPreview = false
        overlay = DimOverlay()
        keysEnabled = UserDefaults.standard.object(forKey: Self.keysEnabledKey) as? Bool ?? true
        Log.trim()
        Log.write("MacBrightness \(Updates.currentVersion) started")
        configureLoginItemOnFirstLaunch()
        rescan()
        observeDisplays()
        keys.handler = { [weak self] press, fine in
            MainActor.assumeIsolated { self?.brightnessKey(press, fine: fine) ?? false }
        }
        if keysEnabled { startKeys(prompt: !UserDefaults.standard.bool(forKey: Self.keysPromptedKey)) }
        // An update restarts the app: not while a change is still being sent.
        updates.isBusy = { [brightness] in brightness.isBusy }
        updates.start()
    }

    /// A static model for README screenshots: no displays are touched.
    public init(preview monitors: [Monitor], levels: [CGDirectDisplayID: Double]) {
        isPreview = true
        overlay = nil
        keysEnabled = true
        self.monitors = monitors
        self.levels = levels
        openAtLogin = true
    }

    // MARK: Displays

    /// Look for monitors again and read their brightness, off the main thread.
    public func rescan() {
        guard !isPreview else { return }
        rescanGeneration &+= 1
        let generation = rescanGeneration
        scanning = true
        let names = Self.screenNames()
        let brightness = brightness
        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) {
                brightness.refresh(names: names)
            }.value
            guard let self, self.rescanGeneration == generation else { return }
            var levels: [CGDirectDisplayID: Double] = [:]
            for monitor in found { levels[monitor.id] = brightness.level(of: monitor.id) }
            self.monitors = found
            self.levels = levels
            self.overlay?.sync(levels: levels)
            self.scanning = false
        }
    }

    /// Displays come and go, and wake up unable to answer for a moment: look again once they settle.
    private func observeDisplays() {
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rescan(after: 2) }
        })
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rescan(after: 3) }
            })
        }
    }

    private func rescan(after seconds: Double) {
        rescanTask?.cancel()
        rescanTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.rescan()
        }
    }

    /// The panel opened: the monitor's own buttons may have changed its brightness meanwhile.
    func panelOpened() {
        guard !scanning else { return }
        rescan()
    }

    /// Set a monitor's brightness from the slider.
    func setLevel(_ display: CGDirectDisplayID, _ level: Double) {
        let applied = brightness.set(display, to: level)
        levels[display] = applied
        overlay?.set(display, opacity: Brightness.dimOpacity(for: applied))
    }

    private static func screenNames() -> [CGDirectDisplayID: String] {
        var names: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            if let id = screen.displayID { names[id] = screen.localizedName }
        }
        return names
    }

    // MARK: Brightness keys

    func setKeysEnabled(_ on: Bool) {
        keysEnabled = on
        UserDefaults.standard.set(on, forKey: Self.keysEnabledKey)
        if on { startKeys(prompt: true) } else { stopKeys() }
    }

    private func startKeys(prompt: Bool) {
        UserDefaults.standard.set(true, forKey: Self.keysPromptedKey)
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        if AXIsProcessTrustedWithOptions(options), keys.start() {
            keysNeedAccess = false
            accessWatch?.cancel()
            Log.write("brightness keys on")
            return
        }
        keysNeedAccess = true
        Log.write("brightness keys wait for the Accessibility permission")
        // Start as soon as the permission is given in System Settings.
        accessWatch?.cancel()
        accessWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, self.keysEnabled else { return }
                if AXIsProcessTrusted() {
                    self.startKeys(prompt: false)
                    return
                }
            }
        }
    }

    private func stopKeys() {
        accessWatch?.cancel()
        keys.stop()
        keptKeys.removeAll()
        keysNeedAccess = false
        Log.write("brightness keys off")
    }

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// A brightness key went down or up. The keys work on the display under the pointer; on the
    /// Mac's own screen, or a monitor without DDC, they are left to macOS.
    private func brightnessKey(_ press: BrightnessKeys.Press, fine: Bool) -> Bool {
        guard press.down else {
            return keptKeys.remove(press.up) != nil
        }
        guard let screen = Self.screenUnderPointer(), let id = screen.displayID,
              monitors.contains(where: { $0.id == id && $0.hasDDC }),
              let level = brightness.step(id, up: press.up, fine: fine) else {
            keptKeys.remove(press.up)
            return false
        }
        levels[id] = level
        overlay?.set(id, opacity: Brightness.dimOpacity(for: level))
        hud.show(level: level, on: screen)
        keptKeys.insert(press.up)
        return true
    }

    private static func screenUnderPointer() -> NSScreen? {
        let screens = NSScreen.screens
        if let index = Monitors.screenIndex(at: NSEvent.mouseLocation, in: screens.map(\.frame)) {
            return screens[index]
        }
        return NSScreen.main
    }

    // MARK: Open at login

    /// Open at login by default the first time the app runs; after that the user's choice wins.
    private func configureLoginItemOnFirstLaunch() {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: Self.loginItemConfiguredKey) {
            defaults.set(true, forKey: Self.loginItemConfiguredKey)
            setOpenAtLogin(true)
        }
        refreshLoginItem()
    }

    func refreshLoginItem() {
        let state = SMAppService.mainApp.status
        openAtLogin = state == .enabled || state == .requiresApproval
        loginItemNeedsApproval = state == .requiresApproval
    }

    func setOpenAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            actionError = nil
        } catch {
            actionError = "Couldn't change the login item: \(error.localizedDescription)"
        }
        refreshLoginItem()
    }

    func openLoginItemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func openLog() {
        NSWorkspace.shared.open(Log.url)
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
