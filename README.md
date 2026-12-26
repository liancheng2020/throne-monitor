# Throne Monitor

[English](README.en.md) · [更新日志](CHANGELOG.md) · [贡献指南](CONTRIBUTING.md) · [隐私与安全](SECURITY.md) · [MIT](LICENSE)

**v0.1.3 · macOS 14+ · Apple Silicon / Intel**。独立开发的 macOS 菜单栏工具，不隶属于 Throne。查看全机上下行网速、Throne 代理用量、节点占比和应用排行。数据保留在本机，不需要管理员权限或第三方服务。

![近七天代理流量与应用排行，使用模拟数据](docs/screenshots/analytics-light.png)

## 安装

如 [Releases](https://github.com/liancheng2020/throne-monitor/releases) 有标记为 `notarized` 的正式包，下载 DMG 和对应的 `.dmg.sha256` 到同一目录。在该目录中运行（以 v0.1.3 为例）：

```bash
shasum -a 256 -c ThroneMonitor-0.1.3-universal-notarized.dmg.sha256
```

确认输出为 `OK` 后退出旧版，打开 DMG，将应用拖到「应用程序」，推出磁盘后再启动。入口在菜单栏。校验失败请勿安装。仅有 `adhoc` 测试包或系统阻止打开时，建议按下文从源码构建，不要关闭系统安全保护。

## 先试用，无需 Throne

在 macOS 安装支持 Swift 6 的 Xcode，确认 `swift --version`。在仓库根目录运行：

```bash
swift run ThroneMonitor --demo
```

演示模式使用当天 16:30 的模拟快照，自动打开统计窗口。可切换时间范围、粒度、排序和单位。演示不连接真实数据库、不读取实际网速或代理状态，不改变登录项或已保存偏好。退出后不保留演示数据。

<details>
<summary>更多演示截图：快捷面板、设置、深色趋势图</summary>

<img src="docs/screenshots/quick-panel-light.png" width="315" alt="浅色菜单栏快捷面板，模拟数据">
<img src="docs/screenshots/quick-panel-dark.png" width="315" alt="深色菜单栏快捷面板，模拟数据">

<img src="docs/screenshots/settings-light.png" width="460" alt="通用与显示，演示模式">

![今日流量趋势，深色显示，模拟数据](docs/screenshots/analytics-dark.png)

</details>

## 使用本机数据

1. 确认 Throne 已生成统计数据库。默认路径为 `~/Library/Preferences/Throne/config/throne_stats.db`。
2. 已安装的用户直接启动应用。源码用户退出演示实例，在仓库根目录构建并启动：

   ```bash
   bash scripts/build-app.sh
   open build/ThroneMonitor.app
   ```

3. 从菜单栏打开快捷面板。路径不同时进入「设置 → 数据源」选择统计库并检测连接。无代理统计时仍可查看全机网速。

本机构建使用 ad-hoc 签名。运行 `bash scripts/package-dmg.sh` 可在 `build/release/` 生成双架构测试包和校验文件。正式签名、公证和发布步骤见[发布指南](docs/RELEASE.md)。

## 如何读数

| 指标 | 来源与边界 |
| --- | --- |
| 全机网速 | 物理网卡计数差，默认每秒刷新；不代表代理专用网速。休眠唤醒或网卡切换会重置采样基线。 |
| 代理分钟均值 | 最近有效分钟内的总量除以 60。仅有直连时显示零；超过 3 分钟的记录只作历史参考。 |
| 代理总量、趋势和节点占比 | 只读查询 `config_traffic_hour` 和 `config_traffic_minute`，排除 Direct。内置 ID -101 或协议为 direct 视为直连，仅协议为空时按 Direct 名称兜底。 |
| 应用排行 | 来自 `app_traffic_*`，是独立维度，不与节点总量相加。 |
| 流量单位 | 默认 KB / MB / GB（1000 进制），可选 KiB / MiB / GiB（1024 进制），速率遵循同一进制。 |

时间窗口左闭右开。统计依赖 Throne 将已归档分钟累加到小时表后删除原记录；不同版本的库结构和归档策略可能不兼容。SQLite 使用只读连接和单次查询事务快照，兼容 WAL。已归档整小时无法拆分到分钟或非整点时区的日界线。数值不等同于服务商账单。

## 验证与排障

```bash
swift test
bash scripts/reconcile.sh --synthetic
```

以上无需真实库。只在本机核对真实用量时使用以下命令，日期替换为数据库覆盖范围：

```bash
bash scripts/reconcile.sh --mode dynamic
bash scripts/reconcile.sh --from 2026-01-01 --to 2026-01-08 --granularity day
```

- 对账退出码：0 表示至少一个窗口有有效样本且全部核对一致，1 为错误或不一致，2 为所有窗口均缺有效样本。默认包含动态窗口及固定回归窗口；自定义窗口可单独执行或配合 `--mode all`，不可与 `dynamic`、`fixed` 混用。
- 检查文件存在、读取权限及数据库结构。不要修改源库或单独移动活动数据库的 WAL 文件。对账时若发生新写入，改用已结束的时间段复测。
- 演示截图：`bash scripts/capture-screenshots.sh`。只在图形会话运行，需屏幕录制权限，输出到 `docs/screenshots/`。性能采样参见 `bash scripts/soak-test.sh --help`，仅供本机使用。
- 默认对账不输出节点名称、协议、代理端点或网卡计数。请勿公开真实对账输出、订阅信息、路径或数据库。详见[隐私与安全](SECURITY.md)。

## 参与项目

欢迎提交脱敏问题与 PR，详见[贡献指南](CONTRIBUTING.md)。源代码按 [MIT License](LICENSE) 授权，版权归 Throne Monitor contributors。
