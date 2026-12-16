<p align="center"><img src="Resources/AppIcon.png" width="96" alt="Xingzhe app icon"></p>

# Xingzhe · 醒着

Keep your Mac awake from the menu bar.

Xingzhe is a small native macOS utility built with Swift and AppKit. It lives in the menu bar, with no regular window or Dock icon.

[简体中文](README.zh-CN.md) · [Download](https://github.com/kokafang/Xingzhe/releases/latest) · [Report an issue](https://github.com/kokafang/Xingzhe/issues)

## Requirements

One universal ZIP supports Intel and Apple silicon. Choose the mode based on your macOS version.

| macOS | Features | Approval |
| --- | --- | --- |
| 13 and later | Both modes | Allow the background service in System Settings |
| 11 and 12 | Both modes, experimental | Approve the administrator prompt on first activation and after helper changes |
| 10.13 through 10.15 (Intel) | Open-lid idle prevention only | No privileged service |

Intel and legacy systems have build and automated test coverage. The legacy administrator prompt and physical lid behavior still need testing on those Macs. Confirm the sun appears before closing the lid.

## Install

1. Download the ZIP from [Releases](https://github.com/kokafang/Xingzhe/releases/latest) and extract it.
2. Move **醒着.app** to **Applications**, then open it.
3. Click the moon icon in the menu bar and turn on **一直醒着** (Stay Awake) or **只醒一次** (Wake Once).
4. On macOS 13 and later, allow Xingzhe / 醒着 under **System Settings → General → Login Items & Extensions** if requested, then turn on the switch again. On some versions the page is called **Login Items**. On 11 and 12, use the system administrator prompt instead.

For an older unsigned release, download the latest notarized version. macOS may still show its normal first-open confirmation for an app downloaded from the internet.

The sun icon means Keep Awake is enabled. The moon means it is disabled. The app requests login startup on macOS 13 and later. **Keep Awake starts off each time the app launches**. Turn it off and quit the app before removing it.

## Awake modes

On macOS 11 and later the switches are mutually exclusive. Either switch directly starts its mode. Both can be off.

- **一直醒着** (Stay Awake): keep running until manually switched off.
- **只醒一次** (Wake Once): keep running immediately, then turn off on the first lid opening after a lid close. The next session needs another manual activation.

Selecting the other mode keeps the current helper session and original recovery journal. Both switches start off after relaunch. Wake Once requires a readable MacBook lid sensor; missing detection prevents activation and monitoring failure ends the one-shot session.

Restoration preserves the original settings: another app may still prevent sleep. Physical lid behavior needs verification on the target Mac.

## Updates

Click **检查更新…** (Check for Updates) in the menu bar menu. You can also enable **自动检查更新** for daily checks. Xingzhe asks before enabling automatic checks and before installing; automatic downloads and silent installation are disabled.

The updater shows release notes and progress, verifies the signed feed and archive, then installs and restarts. Before quitting, Xingzhe confirms that an active helper session restored the original power setting. Failed restoration pauses installation. After restart, Keep Awake is off. macOS 13 and later refresh the service on build changes. Versions 11 and 12 check the signed helper at the next activation.

Versions 1.0.2 and older need one manual upgrade to the latest version. Later upgrades can be installed from within the app.

## What it does

macOS 10.13–10.15 uses temporary system and display idle assertions only. Closing the lid may still put the Mac to sleep. Wake Once is disabled. The following helper behavior applies to macOS 11 and later.

- Prevents system sleep while Keep Awake is enabled and uses temporary IOKit assertions to keep the display active and suppress idle locking.
- Reapplies the sleep-prevention setting if another utility resets it during an active session, then verifies the setting.
- Restores the setting captured before enabling when you turn it off, quit, disconnect, or stop sending heartbeats for 20 seconds.
- Persists a recovery journal so the background service can restore settings after a crash; failed restoration is retried.
- Leaves password settings untouched and does not unlock a manually locked screen.

Lid-closed behavior must be tested on the target Mac, on battery and on AC power. Reading back the power setting is not a substitute for that test. Managed-device policies may limit idle-lock suppression. Recovery cannot run while the background service is forcibly stopped or removed.

## Build and test

Use a Mac with a recent Xcode, its command-line tools and Swift 5 back-deployment libraries installed.

```sh
git clone https://github.com/kokafang/Xingzhe.git
cd Xingzhe
bash scripts/build.sh
python3 scripts/test-launch-path.py
```

The app is generated at `build/醒着.app`. The build runs recovery and local-XPC timeout tests, compiles the app and helper, signs them locally, and validates the signatures and property lists. Sparkle 2.9.6 is bundled for signed updates; its official distribution is downloaded and checksum-verified by the build script.

Create a shareable ZIP with the app, documentation, license notices, and a SHA-256 checksum:

```sh
export CODE_SIGN_IDENTITY="Developer ID Application: YOUR NAME (TEAM_ID)"
export NOTARY_PROFILE="YOUR_KEYCHAIN_PROFILE"
bash scripts/package-release.sh
```

The build writes `Xingzhe-1.3.0-macOS-universal.zip`, `SHA256SUMS.txt` and `appcast.xml` to `build/releases/1.3.0/`. Release signing requires a Developer ID Application certificate with its private key, a validated notarytool Keychain profile, and the maintainer’s Sparkle signing key. Register credentials interactively with `xcrun notarytool store-credentials YOUR_KEYCHAIN_PROFILE`. Never put passwords or private keys in the repository. Packaging notarizes and staples the app before generating the final ZIP and Sparkle signatures.

## How it works

On macOS 13 and later, the app uses `SMAppService` and authenticated NSXPC. On macOS 11 and 12, `SMJobBless` installs a separate signed helper. It validates the sender of every XPC request and reply. Both helpers run fixed `pmset` operations and share one exclusive lock for recovery. The older job on upgraded systems exits after checking for recovery. Its files in `/Library/PrivilegedHelperTools` and `/Library/LaunchDaemons` can remain after app removal.

Local builds are ad-hoc signed by default. The older service requires Developer ID signatures. Forks must adapt the identifiers and signing requirements in `Resources/Info.plist`, `Resources/LegacyInfo.plist`, `Resources/LegacyLaunchd.plist` and `Sources/Shared/LegacyTransport.swift` to their own identity.

Before changing `SleepDisabled`, the helper stores the original value in a recovery journal. A session sends a heartbeat every five seconds, with at most one heartbeat in flight. The helper uses adaptive scheduling; replies may take up to 12 seconds before the client ends the session, while the helper retains its 20-second lease. The helper restores the original value when that session ends or expires. Temporary display and user-activity assertions live in the app process.

| Directory | Purpose |
| --- | --- |
| `Sources/App` | Menu bar UI, service client, temporary idle assertions |
| `Sources/Helper` | Privileged service and system power backend |
| `Sources/Legacy` | Authenticated macOS 11–12 listener |
| `Sources/Shared` | Recovery engine, XPC protocol, signature verification |
| `Tests` | Recovery and failure-path tests |
| `Resources` | App icon and application/service configuration |
| `scripts` | Build, packaging, and launch-path regression checks |

## License

The source code is licensed under the [MIT License](LICENSE). The supplied application artwork is excluded from that license; see [NOTICE](NOTICE).

## Maintainer release workflow

The original project's EdDSA key lives in the maintainer's login Keychain under the Sparkle account `local.xingzhe.awake`. Never commit or upload a private key. For a fork, generate your own key with `build/dependencies/Sparkle-2.9.6/bin/generate_keys --account YOUR_ACCOUNT` and change the feed URL, public key and signing account in the scripts.

Increment both version fields in `Resources/Info.plist` and `Resources/LegacyInfo.plist`, add `updates/release-notes/VERSION.html`, update the changelog, and commit/merge the reviewed changes to `main`. Run `bash scripts/publish-release.sh`. It builds, signs and verifies the update, publishes immutable release assets, verifies their hashes, and only then commits the signed feed. If publishing fails, restore the matching signed feed asset or publish a new version.

Run `python3 scripts/test-updates.py` on the signing Mac for isolated end-to-end Sparkle tests. Test applications do not register the production helper or change power settings. See [third-party notices](THIRD_PARTY_NOTICES.md).
