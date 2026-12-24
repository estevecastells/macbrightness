<div align="center">

<img src="app/Resources/AppIcon.png" width="128" alt="MacBrightness icon"/>

<h1>MacBrightness</h1>

<p><strong>Your external monitor's brightness, from the menu bar and the brightness keys.</strong><br/>
A tiny menu bar app for macOS that sets a monitor's own backlight over DDC/CI. About 20 MB of memory, and nothing else running.</p>

<a href="https://github.com/estevecastells/macbrightness/releases/latest/download/MacBrightness-macos-arm64.zip"><img src="https://img.shields.io/badge/Download_for_Mac-Apple_Silicon-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="Download MacBrightness for Mac (Apple Silicon)" height="44"/></a>

<p>
<a href="https://github.com/estevecastells/macbrightness/releases/latest"><img src="https://img.shields.io/github/v/release/estevecastells/macbrightness?label=latest&style=flat-square" alt="Latest release"/></a>
<img src="https://img.shields.io/badge/macOS-14%2B-555?style=flat-square&logo=apple" alt="macOS 14 or later"/>
<a href="https://github.com/estevecastells/macbrightness/actions/workflows/ci.yml"><img src="https://github.com/estevecastells/macbrightness/actions/workflows/ci.yml/badge.svg" alt="CI"/></a>
<a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue?style=flat-square" alt="MIT license"/></a>
</p>

**Or install in one line** (no password; checksum and signature verified):

</div>

```sh
curl -fsSL https://raw.githubusercontent.com/estevecastells/macbrightness/main/scripts/get.sh | bash
```

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel-dark.png">
    <img src="docs/images/panel-light.png" width="320" alt="MacBrightness's menu: a brightness slider for each external monitor, a Brightness keys checkbox, and the open at login and update settings">
  </picture>
</p>

## Why

macOS only sets the brightness of Apple's own displays. Most other monitors take it over DDC/CI, the same cable that carries the picture, but you need an app to send it. The apps that do are full display managers (virtual screens, resolutions, streaming, colour) that sit on hundreds of megabytes of memory. MacBrightness does the brightness and nothing else.

## What it does

- **A slider per monitor** in the menu bar. From `0 %` to `100 %` it sets the monitor's real backlight over DDC, so blacks stay black and you save power; dragging or pressing brightness down past `0 %` adds per-monitor software dimming down to `−85 %` for dark rooms (excluded from screenshots and screen sharing).
- **The brightness keys** work on the monitor under the pointer, with the level shown in the top right corner like macOS's own. Hold Option-Shift for finer steps. On the Mac's own screen the keys stay with macOS.
- **Several monitors**, each with its own level, matched to their DDC connection by make, model and serial number.
- **Follows your setup:** it looks again when a monitor is plugged in or the Mac wakes up, and reads the level again when you open the menu, in case you changed it with the monitor's own buttons.
- **Small.** About 20 MB of memory and no CPU while you don't touch it.
- **Updates itself.** It checks GitHub for new releases and installs them after verifying their Ed25519 signature and checksum. You can turn that off in its menu.

## Install

On an Apple silicon Mac with macOS 14 or later, run the one-line installer above. It downloads the latest release and checks its checksum and that the app is signed with MacBrightness's release certificate, and also its build attestation if you have the GitHub CLI. Then it installs **MacBrightness.app** into `/Applications` and opens it. It adds itself to Login Items, so it starts with your Mac.

Or [download the app](https://github.com/estevecastells/macbrightness/releases/latest/download/MacBrightness-macos-arm64.zip), unzip it and move it to Applications. It is signed but not notarized, so the first time macOS may refuse to open it: go to **System Settings → Privacy & Security** and click **Open Anyway**.

For the brightness keys, MacBrightness asks for **Accessibility** in **System Settings → Privacy & Security**. It needs it to see the brightness keys before macOS does. The sliders work without it.

**Uninstall:** quit MacBrightness from its menu and move the app to the Trash. From a clone of this repository, `make uninstall` does both and also removes the login item.

### Homebrew

```sh
brew tap estevecastells/tap
brew install --cask --no-quarantine estevecastells/tap/macbrightness
```

### From source

You need the Xcode Command Line Tools (Swift 5.10 or later).

```sh
git clone https://github.com/estevecastells/macbrightness.git
cd macbrightness
make install   # builds build/MacBrightness.app, installs it into /Applications and opens it
make check     # DDC, matching, step and key checks
make log       # follow ~/Library/Logs/macbrightness.log
```

From the command line, `/Applications/MacBrightness.app/Contents/MacOS/MacBrightness --list` shows each monitor and its brightness, and `--set 60` sets every monitor to 60 %.

## How it works

On Apple silicon, each external display has an `IOAVService` that carries I²C messages to the monitor. MacBrightness sends DDC/CI "get" and "set" messages for VCP code 0x10, the monitor's luminance, through it. The service is private IOKit API, looked up when the app starts, so a macOS without it turns the sliders off instead of crashing. Each message is checked before it is believed, and while you hold a key or drag a slider only the newest level is sent, so the monitor never falls behind. Below `0 %`, DDC stays at `0` and a click-through black window dims that display further (`sharingType = .none`, so screenshots and screen sharing stay at normal brightness); at `0 %` and above, no overlay window exists.

The brightness keys reach macOS as key events with their own key codes (an Apple keyboard on macOS 27) or as "system defined" events (older versions, other keyboards). An event tap at the hardware level sees both first: on a monitor that answers DDC it changes the brightness and keeps the key from macOS; anywhere else it lets the key through.

## Limitations

- **Apple silicon only.** Intel Macs reach DDC another way, which MacBrightness doesn't implement.
- **The monitor must answer DDC/CI.** Most do, but some have it off in their own menu, and some docks, adapters and the HDMI port of a few Macs don't pass it through. The menu says when a monitor doesn't answer.
- **Brightness only.** No contrast, volume, input switching or resolutions.
- **Some monitors take a moment** to apply a change, and a few drop a message now and then; MacBrightness reads the level again when you open its menu.
- **Another app doing DDC at the same time**, such as BetterDisplay, MonitorControl or Lunar, can answer in the middle of MacBrightness's messages. Quit the other one.

## More open-source macOS apps

- **[MenuNest](https://github.com/estevecastells/menunest)** — Group macOS menu bar icons in a dropdown bar below the notch (Bartender / Ice alternative)
- **[MacDimScreen](https://github.com/estevecastells/macdimscreen)** — Warm and dim your Mac screen after sunset, including on M5 Macs (f.lux alternative)
- **[MacFanOptimizer](https://github.com/estevecastells/macfanoptimizer)** — Automatic, temperature-driven fan control for Apple Silicon MacBooks (Macs Fan Control alternative)
- **[WebcamBright](https://github.com/estevecastells/webcam-bright)** — Auto exposure for your face instead of the window behind you on USB webcams
- **[MacDetour](https://github.com/estevecastells/macdetour)** — Menu bar switch that routes only blocked IPs through your own SSH tunnel
- **[Vroom](https://github.com/estevecastells/vroom)** — Record screen, camera and mic to your own Cloudflare R2 with instant share links (Loom alternative)

Install any of these via Homebrew: `brew tap estevecastells/tap` ([homebrew-tap](https://github.com/estevecastells/homebrew-tap)).

## License

MIT. See [LICENSE](LICENSE).
