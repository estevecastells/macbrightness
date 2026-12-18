# Security policy

MacBrightness is a menu bar app that runs as your user, never as root. It records nothing and sends nothing about you anywhere.

Its only network access is the update check: an HTTPS request to GitHub's API for the latest release of this repository, 15 seconds after launch and then every 6 hours, and downloads from GitHub when there is an update. An update is installed only if `SHA256SUMS.sig` verifies against an Ed25519 public key built into the app and the download matches its checksum, bundle identifier and version. See [docs/RELEASING.md](docs/RELEASING.md).

## Reporting

Please report vulnerabilities privately via [GitHub security advisories](https://github.com/estevecastells/macbrightness/security/advisories/new), not public issues.

## What it touches

- **Your external displays**, over DDC/CI: it reads and sets their brightness (VCP code 0x10) through IOAVService, a private IOKit API looked up at run time. It sends no other DDC command.
- **Accessibility**, only if the brightness keys are on, which you grant in System Settings → Privacy & Security → Accessibility. MacBrightness uses it for an event tap that sees system-defined key events and keeps the brightness keys from macOS when it handles them. It reads no other keys.
- **The app bundle itself**, replaced in place when an update installs.
- **A Login Items entry**, which you can turn off from the menu or in System Settings → General → Login Items.
- **Its preferences** (`io.github.estevecastells.macbrightness`) and its log, `~/Library/Logs/macbrightness.log` (emptied above 1 MB).
