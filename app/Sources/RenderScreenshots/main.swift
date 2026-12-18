// Renders the README's pictures from the real views: `swift run RenderScreenshots ../docs/images`.
import AppKit
import MacBrightnessUI

let folder = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "../docs/images")
_ = NSApplication.shared
MainActor.assumeIsolated {
    do {
        try Screenshots.render(into: folder)
        print("rendered into \(folder.path)")
    } catch {
        print("failed: \(error)")
        exit(1)
    }
}
