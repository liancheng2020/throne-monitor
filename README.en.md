# Throne Monitor

[简体中文](README.md) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT](LICENSE)

**v0.1.3 · macOS 14+ · Apple Silicon / Intel**

An independent, unofficial native macOS menu bar utility for Throne. View system-wide network speeds, proxy usage, per-node totals and app rankings. Data stays on this Mac; no administrator privileges or third-party service are required. The interface is currently in Simplified Chinese.

![Proxy traffic and app rankings using simulated data](docs/screenshots/analytics-light.png)

## Install

1. Download the same version's `universal-adhoc.dmg` and `.dmg.sha256` from [GitHub Releases](https://github.com/liancheng2020/throne-monitor/releases). Xcode is not required.
2. Verify the download in Terminal (v0.1.3 example):

   ```bash
   shasum -a 256 -c ThroneMonitor-0.1.3-universal-adhoc.dmg.sha256
   ```

3. After `OK`, open the DMG, drag Throne Monitor to Applications, eject the volume and launch it from Applications. The app appears in the menu bar.

> **Security**
> - v0.1.3 is ad-hoc signed, without a Developer ID signature or Apple notarization.
> - SHA-256 verifies file integrity, not the developer's identity.
> - If macOS blocks the first launch, use **System Settings -> Privacy & Security -> Open Anyway** only after confirming the source and checksum.
> - Stop if verification fails or macOS reports a damaged or malicious app. Do not disable system security protections. See [Apple Support](https://support.apple.com/en-us/102445).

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
- Start the app and open the menu bar panel. For another path, use **设置 -> 数据源** to select and test the database.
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
