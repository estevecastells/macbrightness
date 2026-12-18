#!/bin/bash
# Installs build/MacBrightness.app into /Applications (or ~/Applications when /Applications isn't
# writable) and opens it. The app adds itself to Login Items the first time it runs.
#
#   scripts/install.sh             install (run scripts/build-app.sh first) and open
#   scripts/install.sh uninstall   quit and remove the app and its login item
#
# Run it from the installed copy: the login item and the Accessibility permission belong to it.
# Settings stay in the app's preferences (io.github.estevecastells.macbrightness) and the log in
# ~/Library/Logs/macbrightness.log.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
id="io.github.estevecastells.macbrightness"
built="$root/build/MacBrightness.app"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

say() { printf '\033[1m==> %s\033[0m\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

installed() {
  for dir in /Applications "$HOME/Applications"; do
    [[ -d "$dir/MacBrightness.app" ]] && echo "$dir/MacBrightness.app"
  done
  return 0
}

# Quit the running app the normal way first.
quit_app() {
  pgrep -x MacBrightness >/dev/null || return 0
  osascript -e "quit app id \"$id\"" >/dev/null 2>&1 || true
  for _ in {1..20}; do pgrep -x MacBrightness >/dev/null || return 0; sleep 0.25; done
  pkill -x MacBrightness || true
}

if [[ "${1:-}" == uninstall ]]; then
  quit_app
  while IFS= read -r app; do
    [[ -n "$app" ]] || continue
    "$app/Contents/MacOS/MacBrightness" --remove-login-item || true
    rm -rf "$app"
    # A later install opens at login again, like a first install.
    defaults delete "$id" loginItemConfigured 2>/dev/null || true
    say "Removed $app"
  done < <(installed)
  exit 0
fi

[[ -d "$built" ]] || die "build the app first: scripts/build-app.sh (or make install)"

quit_app

dest="/Applications"
[[ -w "$dest" ]] || dest="$HOME/Applications"
mkdir -p "$dest"
while IFS= read -r app; do
  [[ -n "$app" && "$app" != "$dest/MacBrightness.app" ]] && rm -rf "$app"
done < <(installed)
say "Installing to $dest"
rm -rf "$dest/MacBrightness.app"
ditto "$built" "$dest/MacBrightness.app"
"$lsregister" -u "$built" 2>/dev/null || true
"$lsregister" -f "$dest/MacBrightness.app" 2>/dev/null || true
open "$dest/MacBrightness.app"
say "Done. MacBrightness is in the menu bar. For the brightness keys, allow Accessibility when macOS asks."
