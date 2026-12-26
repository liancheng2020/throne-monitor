# Throne Monitor

[简体中文](README.md) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT](LICENSE)

**v0.1.3 · macOS 14+ · Apple Silicon / Intel**. An independent, unofficial menu bar utility for Throne. View system-wide network speeds, proxy usage, per-node totals and app rankings. The interface is currently in Simplified Chinese.

![Seven days of simulated traffic](docs/screenshots/analytics-light.png)

## Install

Download the universal `adhoc` DMG and the matching `.dmg.sha256` file from the same [GitHub Release](https://github.com/liancheng2020/throne-monitor/releases). No Xcode installation is required.

**v0.1.3 is ad-hoc signed, without a Developer ID signature or Apple notarization.** macOS may block the first launch. SHA-256 verifies file integrity, not the developer's identity.

Open Terminal in the download folder and verify the files (v0.1.3 example):

```bash
shasum -a 256 -c ThroneMonitor-0.1.3-universal-adhoc.dmg.sha256
```

Only proceed on `OK`. Quit the previous version, open the DMG, drag ThroneMonitor to Applications, eject the volume and launch the app from Applications. Look in the menu bar.

### Installation FAQ

- **Developer cannot be verified?** Only if you trust the source, the checksum matches and there is no sign of tampering, try launching once, then go to **System Settings → Privacy & Security**. Find Throne Monitor, select **Open Anyway** and confirm. See [Apple Support](https://support.apple.com/en-us/102445).
- **No Open Anyway button?** Managed devices may restrict this option. Contact your administrator or build from source below. Do not disable system security protections.
- **Checksum mismatch, damaged app or malware warning?** Stop. Do not override the warning. Check the source, version and checksum, and report persistent problems.

## Try it without Throne

Install Xcode with a Swift 6 toolchain. From the repository root:

```bash
swift run ThroneMonitor --demo
```

The analytics window opens with synthetic data frozen at 16:30 local time. Explore the date filters, charts and rankings. Demo mode uses an in-memory SQLite database, simulated speeds and temporary preferences. It does not read the real traffic database or modify login items.

## Build and run locally

Quit the demo, then run:

```bash
bash scripts/build-app.sh
open build/ThroneMonitor.app
```

Open the menu bar panel. The default database is `~/Library/Preferences/Throne/config/throne_stats.db`. Choose **设置 → 数据源** to change it. To build a universal ad-hoc DMG and checksum in `build/release/`, run `bash scripts/package-dmg.sh`. See the [release guide](docs/RELEASE.md) for distribution and optional notarization.

- Menu bar speeds measure system-wide physical network interfaces, not proxy speeds. Proxy rates are minute averages; samples older than three minutes are marked historical.
- Proxy totals exclude Direct traffic. App rankings are a separate dimension and must not be added to node totals. The current schema assumes hourly archives and remaining minute rows are disjoint. Figures may differ from billing records.
- Default units are decimal (KB/MB/GB). Binary units (KiB/MiB/GiB) are also available.
- The app opens the selected statistics database read-only and does not upload usage. Never post live database files, proxy details, personal paths or unredacted logs.

## Offline checks

```bash
swift test
bash scripts/reconcile.sh --synthetic
```

To regenerate [light](docs/screenshots/quick-panel-light.png) and [dark](docs/screenshots/analytics-dark.png) screenshots, run `bash scripts/capture-screenshots.sh` from a graphical macOS session with Screen Recording permission. The script targets demo windows only.

Licensed under the [MIT License](LICENSE). Copyright Throne Monitor contributors.
