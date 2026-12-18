# Releasing

Releases are built and published by `.github/workflows/release.yml` when a version tag is pushed.

1. Bump `VERSION` (for example `0.3.0`).
2. If the panel changed, update the README's screenshots (`make screenshots`).
3. Check that `make build` and `make check` pass, then commit: `Release v0.3.0`.
4. Tag and push:
   ```sh
   git tag v0.3.0 && git push origin main v0.3.0
   ```
5. The workflow checks that the tag matches `VERSION`, runs the checks, builds and smoke-tests the app, signs it, and publishes a GitHub release with:
   - `MacBrightness-macos-arm64.zip`: the menu bar app
   - `SHA256SUMS`
   - `SHA256SUMS.sig`: the Ed25519 signature the in-app updater checks, made with the `UPDATE_SIGNING_KEY` secret. The workflow fails rather than publish an unsigned release.
6. Check it: `MACBRIGHTNESS_DOWNLOAD_ONLY=1 bash scripts/get.sh` downloads the latest release and verifies it without installing anything.

Asset names carry no version, so `releases/latest/download/<asset>` always resolves to the newest release. `scripts/get.sh` and the in-app updater depend on this.

To build the same zip locally, run `scripts/package-release.sh` (output goes to `dist/`; it doesn't sign the checksums).

## In-app updates

The app checks `releases/latest` 15 seconds after launch and then every 6 hours. With **Install updates automatically** on (the default), it downloads the zip and verifies `SHA256SUMS.sig` against the public keys in `UpdateConfig.publicKeys` (`app/Sources/MacBrightnessKit/Updater.swift`). Then it checks the zip's checksum, bundle identifier, version and code signature, swaps the app bundle and relaunches. An update waits while a brightness change is still being sent.

To try a release JSON without publishing one, open the app with `open --env MACBRIGHTNESS_UPDATE_FEED=file:///path/release.json /Applications/MacBrightness.app`.

## Repository secrets

| Secret | What it is | Backup (login keychain, generic password) |
| --- | --- | --- |
| `UPDATE_SIGNING_KEY` | Ed25519 private key for `SHA256SUMS.sig` (base64 raw) | `MacBrightness update signing key` |
| `MACBRIGHTNESS_SIGNING_P12` | The "MacBrightness Release Signing" code signing identity, a base64 `.p12` | `MacBrightness release signing p12 (base64)` |
| `MACBRIGHTNESS_SIGNING_P12_PASSWORD` | Its password | `MacBrightness release signing p12 password` |

A secret can't be read back from GitHub, so keep the backups. To restore one: `security find-generic-password -s "<name>" -w | gh secret set <SECRET> -R estevecastells/macbrightness`.

## Code signing

The app is signed with a self-signed certificate, "MacBrightness Release Signing". It is not a Developer ID, so a browser download still needs a one-time **Open Anyway** (`get.sh` avoids it because `curl` doesn't set the quarantine flag). It does give the app a stable designated requirement. macOS ties the Accessibility permission to it, so they survive updates. An ad-hoc signature changes with every build, and macOS would ask again after each one. That's why the workflow refuses to publish without the identity.

The signing key never shares a job with build code:

- The `build` job builds and tests with no secrets and uploads an ad-hoc-signed app.
- The `sign` job checks out only `app/MacBrightness.entitlements`. It imports the identity non-extractable into a temporary keychain that only `codesign` may use, re-signs the app with the hardened runtime, and deletes the keychain.
- The `publish` job signs `SHA256SUMS` with `UPDATE_SIGNING_KEY` and runs nothing but the repository's own `scripts/sign-update.swift`.

`scripts/build-app.sh` uses the same identity when it is in your keychain, so a local `make install` and the releases share the permissions. Contributors without it get "MacBrightness Local Signing" (`scripts/make-signing-cert.sh`) or an ad-hoc signature.

## Rotating the update signing key

Installed apps only accept a release signed by a key in `UpdateConfig.publicKeys`, so a new key needs one bridging release:

1. Generate a pair with `swiftc -O -o /tmp/sign-update scripts/sign-update.swift && /tmp/sign-update --generate` and back up the private key in the keychain.
2. Put the new public key first in `UpdateConfig.publicKeys`, keeping the current one after it, and release as usual. That release is still signed with the current secret.
3. Once it's published, replace the `UPDATE_SIGNING_KEY` secret with the new private key. Later releases are signed with it, and the old public key can be dropped from the list.

Replacing the code signing certificate makes macOS ask for the Accessibility permission once more, after the update that brings it. Update `cert_sha1` in `scripts/get.sh` to the new certificate's SHA-1 (`security find-certificate -c "MacBrightness Release Signing" -Z`) in the same release, or the installer refuses it.
