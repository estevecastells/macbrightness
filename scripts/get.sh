#!/bin/bash
# Install or update MacBrightness from the latest GitHub release:
#
#   curl -fsSL https://raw.githubusercontent.com/estevecastells/macbrightness/main/scripts/get.sh | bash
#
# Environment options:
#   MACBRIGHTNESS_VERSION=v0.2.0   install a specific release (default: latest)
#   MACBRIGHTNESS_DOWNLOAD_ONLY=1  download and verify into a temporary folder, then stop
#
# Downloads with curl don't get macOS's quarantine flag, so the app (signed, but not notarized)
# opens without a Gatekeeper prompt. Before anything is installed, the checksum is verified, the
# app must be signed with MacBrightness's release certificate, and the build attestation is checked
# when the GitHub CLI is installed and logged in.
set -euo pipefail

repo="estevecastells/macbrightness"
asset="MacBrightness-macos-arm64.zip"
id="io.github.estevecastells.macbrightness"
# SHA-1 of the "MacBrightness Release Signing" certificate. Its private key exists only in the
# repository's secrets (and their backup), so a match proves the app is a MacBrightness release,
# whoever served the download. Update it when the certificate is replaced (docs/RELEASING.md).
cert_sha1="6618D7B5145A222F85B026D99D6C03C4B99F6100"

say() { printf '\033[1m==> %s\033[0m\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

[[ "$(uname -s)" == Darwin ]] || die "MacBrightness only runs on macOS"
[[ "$(uname -m)" == arm64 ]] || die "release builds are for Apple silicon; on an Intel Mac, build from source (make install)"
major="$(sw_vers -productVersion | cut -d. -f1)"
(( major >= 26 )) || die "macOS 26 or later is required"

version="${MACBRIGHTNESS_VERSION:-latest}"
if [[ "$version" == latest ]]; then
  base="https://github.com/${repo}/releases/latest/download"
else
  base="https://github.com/${repo}/releases/download/${version}"
fi

tmp="$(mktemp -d)"
[[ -n "${MACBRIGHTNESS_DOWNLOAD_ONLY:-}" ]] || trap 'rm -rf "$tmp"' EXIT

say "Downloading MacBrightness (${version})"
for f in SHA256SUMS "$asset"; do
  curl -fsSL -o "${tmp}/${f}" "${base}/${f}" || die "download failed: ${base}/${f}"
done
(cd "$tmp" && grep " ${asset}\$" SHA256SUMS | shasum -a 256 -c -) >/dev/null || die "checksum mismatch; not installing"
say "Checksum verified"
# The checksum proves the file arrived whole; the attestation proves GitHub Actions built it from
# this repository. It needs the GitHub CLI.
if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
  gh attestation verify "${tmp}/${asset}" --repo "$repo" >/dev/null \
    || die "the download's build attestation does not check out; not installing"
  say "Build attestation verified"
else
  say "Skipping the build attestation check (install and log in to the GitHub CLI to enable it)"
fi

mkdir "${tmp}/app"
ditto -x -k "${tmp}/${asset}" "${tmp}/app"
[[ -d "${tmp}/app/MacBrightness.app" ]] || die "the download has no MacBrightness.app; not installing"
codesign --verify --deep --strict \
  -R "=identifier \"${id}\" and certificate leaf = H\"${cert_sha1}\"" "${tmp}/app/MacBrightness.app" 2>/dev/null \
  || die "the app isn't signed with MacBrightness's release certificate; not installing"
say "Signature verified"

if [[ -n "${MACBRIGHTNESS_DOWNLOAD_ONLY:-}" ]]; then
  say "Downloaded and verified in ${tmp}"
  exit 0
fi

# Quit a running copy the normal way first.
if pgrep -x MacBrightness >/dev/null; then
  osascript -e "quit app id \"$id\"" >/dev/null 2>&1 || true
  for _ in {1..20}; do pgrep -x MacBrightness >/dev/null || break; sleep 0.25; done
  pkill -x MacBrightness 2>/dev/null || true
fi

dest="/Applications"
[[ -w "$dest" ]] || dest="${HOME}/Applications"
mkdir -p "$dest"
say "Installing to ${dest}"
rm -rf "${dest}/MacBrightness.app"
ditto "${tmp}/app/MacBrightness.app" "${dest}/MacBrightness.app"
xattr -dr com.apple.quarantine "${dest}/MacBrightness.app" 2>/dev/null || true
open "${dest}/MacBrightness.app"
say "Done. MacBrightness is in the menu bar. For the brightness keys, allow Accessibility when macOS asks."
