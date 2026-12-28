# Throne Monitor

[简体中文](README.md) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT](LICENSE)

**[v0.1.5](https://github.com/liancheng2020/throne-monitor/releases/tag/v0.1.5) · macOS 14+ · Apple Silicon / Intel**

An independent, unofficial native macOS menu bar utility for Throne. View system-wide network speeds, proxy usage, per-node totals and app rankings. Data stays on this Mac; no administrator privileges or third-party service are required. The interface is currently in Simplified Chinese.

![Proxy traffic and app rankings using simulated data](docs/screenshots/analytics-light.png)

## Install

1. [Download the universal DMG](https://github.com/liancheng2020/throne-monitor/releases/download/v0.1.5/ThroneMonitor-0.1.5-universal-adhoc.dmg). No Xcode required.
2. Open the DMG, drag Throne Monitor to Applications, then eject the disk image.
3. Launch the app from Applications to see network speeds and traffic in the menu bar.

**Upgrading:** Quit the old version and replace the app. Preferences and the database path are retained. Check the version at the bottom of Settings.

**Security notes**

- **Signing:** This build is ad-hoc signed, without a Developer ID signature or Apple notarization.
- **First launch blocked:** Only after verifying the source and checksum, go to System Settings → Privacy & Security and select [Open Anyway](https://support.apple.com/en-us/102445).
- **When to stop:** If the checksum fails or macOS reports a damaged or malicious app, stop the installation. Do not disable system security protections.

<details>
<summary>Verify the download (optional, recommended before installation)</summary>

The `.dmg.sha256` file is a checksum, not an installer. Download it from [Assets for the same release](https://github.com/liancheng2020/throne-monitor/releases/tag/v0.1.5). Keep both files in the same folder with their original names, then run this in Terminal from that folder:

```bash
shasum -a 256 -c ThroneMonitor-0.1.5-universal-adhoc.dmg.sha256
```

`OK` means the file matches the checksum. It does not verify the developer's identity.

</details>

## Try the demo

Install Xcode with a Swift 6 toolchain, then run from the repository root:

```bash
swift run ThroneMonitor --demo
```

The demo uses simulated data. It does not connect to Throne, read real traffic or proxy state, change login items or saved preferences, and leaves no demo data after exit.

<details>
<summary>More screenshots</summary>

<img src="docs/screenshots/quick-panel-light.png" width="315" alt="Light quick panel using simulated data">
<img src="docs/screenshots/quick-panel-dark.png" width="315" alt="Dark quick panel using simulated data">
<img src="docs/screenshots/settings-light.png" width="460" alt="Settings page in demo mode">

![Dark traffic trend using simulated data](docs/screenshots/analytics-dark.png)

</details>

## Use local data

- Default database: `~/Library/Preferences/Throne/config/throne_stats.db`
- To change databases, select a file in **设置 → 数据源**, test with **检测连接**, then save with **应用路径**. A failed check or switch leaves the current configuration intact.
- Custom ranges include both dates through today. Ranges longer than 31 days use daily charts.
- System-wide speed remains available when no proxy traffic is present.

Build from source:

```bash
bash scripts/build-app.sh
open .build/apps.noindex/local/ThroneMonitor.app
```

Create a universal ad-hoc DMG with `bash scripts/package-dmg.sh`. See the [release guide](docs/RELEASE.md).

<details>
<summary>Data scope and limitations</summary>

- **System-wide speed:** Difference between physical network-interface counters; it is not proxy-only speed. Sleep/wake and interface changes reset the sampling baseline.
- **Proxy minute average:** Latest valid minute total divided by 60; direct-only traffic shows zero, and samples older than three minutes are historical.
- **Proxy totals, trends and nodes:** Read-only queries of `config_traffic_hour` and `config_traffic_minute`, excluding Direct. Built-in ID `-101` and protocol `direct` are Direct; the name is used only when protocol is empty.
- **App rankings:** From `app_traffic_*`; this is a separate dimension and must not be added to node totals.
- **Units:** Decimal KB / MB / GB by default; optional binary KiB / MiB / GiB, with the same base for rates.

Time windows are half-open. The database depends on Throne archiving minute rows into hourly data, so schema and archive behavior may vary by version. SQLite is opened read-only with a transaction snapshot and WAL support. Archived hours cannot be split into minutes or across non-whole-hour day boundaries. Values are not billing records.

</details>

<details>
<summary>Offline checks and troubleshooting</summary>

No real database is required:

```bash
swift test
bash scripts/reconcile.sh --synthetic
```

To reconcile local usage:

```bash
bash scripts/reconcile.sh --mode dynamic
bash scripts/reconcile.sh --from 2026-01-01 --to 2026-01-08 --granularity day
```

- `0`: checks match and at least one valid sample exists.
- `1`: an error or mismatch occurred.
- `2`: all windows lack valid samples.
- Reconciliation checks permissions and schema. Do not edit the source database or move its active WAL file; use a completed time range if new writes are occurring.
- Screenshot capture requires a graphical session and Screen Recording permission: `bash scripts/capture-screenshots.sh`.
- Default output omits node, endpoint, process and network-interface details. Do not publish live database files, subscriptions, paths or unredacted logs.

</details>

Licensed under the [MIT License](LICENSE). Copyright Throne Monitor contributors.
