# Contributing

Thanks for helping. MacBrightness talks to real monitors, so changes need to be tried on one, not only built.

## Before you open a pull request

- For bigger changes, such as another DDC setting or a new way to pick the display, open an issue first so we can agree on the approach.
- `make build` passes with no new warnings, and `make check` passes.
- You tested the change with MacBrightness installed in /Applications (`make install`), and the pull request says how: your Mac, the macOS version, the monitors and how they are connected (USB-C, HDMI, a dock), and the relevant lines of `~/Library/Logs/macbrightness.log`. `/Applications/MacBrightness.app/Contents/MacOS/MacBrightness --list` shows what each monitor answers.
- No new dependencies.

## Code style

Match the surrounding code. Swift follows the standard Swift API guidelines. Comments explain why, in English. DDC messages, display matching and steps go in `MacBrightnessKit`, where `make check` can cover them without touching a display.
