# Throne Monitor

[简体中文](README.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT](LICENSE)

**v0.1.2 · macOS 14+ · Swift 6**. An independent, unofficial menu bar utility for Throne. View system-wide network speeds, proxy usage, per-node totals and app rankings. The interface is currently in Simplified Chinese.

![Seven days of simulated traffic](docs/screenshots/analytics-light.png)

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

Open the menu bar panel. The default database is `~/Library/Preferences/Throne/config/throne_stats.db`. Choose **设置 → 数据源** to change it. The build produces a locally ad-hoc signed app, not a notarized DMG.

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
