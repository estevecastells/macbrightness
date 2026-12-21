# Agent guide

MacBrightness is a small macOS menu bar app that sets external monitors' brightness over DDC/CI, from a slider in the menu bar or the keyboard's brightness keys. The Swift package is in `app/`:

- `app/Sources/MacBrightnessKit/`: the engine, with no SwiftUI.
  - `DDC.swift`: DDC/CI messages (pure, checked by KitChecks) and the channels to each external monitor through IOAVService (private IOKit, looked up at run time).
  - `Monitors.swift`: the external displays, and which DDC channel reaches which display (by EDID vendor, product and serial).
  - `Brightness.swift`: reads and sets each monitor's brightness off the main thread, sending only the newest level while a key is held or a slider dragged; the brightness key steps.
  - `BrightnessKeys.swift`: the event tap for the brightness keys (needs Accessibility).
  - `Updater.swift`: release check, Ed25519 signature and checksum verification. `MacBrightnessUI/Updates.swift` downloads and installs.
  - `Log.swift`.
- `app/Sources/MacBrightnessUI/`: the app model (`AppModel.swift`), the menu bar panel (`MenuContent.swift`), the on-screen level (`LevelHUD.swift`), per-monitor sub-zero dimming (`DimOverlay.swift`) and `Screenshots.swift`.
- `app/Sources/MacBrightness/`: the entry point, with `--list`, `--set <0-100>`, `--login-item-status` and `--remove-login-item`.
- `app/Sources/KitChecks/`: checks for the DDC messages, display matching, steps and key parsing, run with `make check`.
- `app/Sources/RenderScreenshots/`: renders `docs/images/panel-*.png` from the real view (`make screenshots`).
- `scripts/build-app.sh` builds `build/MacBrightness.app` (Info.plist, hardened runtime with `app/MacBrightness.entitlements`). `scripts/install.sh` installs it into /Applications. The `Makefile` wraps them.
- Releases: `scripts/package-release.sh`, `scripts/sign-update.swift`, `scripts/get.sh` (the one-line installer) and `.github/workflows/release.yml`. See `docs/RELEASING.md`. Never print or commit the signing keys; they live in the login keychain and the repository secrets.

## Before you push

- `make build` must pass with no new warnings, and `make check` must pass.
- Behaviour changes need a test on a real monitor, with MacBrightness installed in /Applications (`make install`): follow `make log`. `/Applications/MacBrightness.app/Contents/MacOS/MacBrightness --list` shows what each monitor answers. Say in the pull request what you checked, on which macOS and which monitor.
- If the panel changes, run `make screenshots` and commit the new images.

## Rules

- Only DDC brightness (VCP 0x10). Never send other VCP codes without a reason in the code: some change inputs, power or factory settings.
- The brightness keys stay with macOS on the Mac's own screen and on monitors that don't answer DDC.
- No third-party dependencies: Apple frameworks only. Private API only where there is no public way, looked up at run time so a missing one turns the feature off instead of crashing.
- Code and comments in English.
