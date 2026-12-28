# Throne Monitor

[English](README.en.md) · [更新日志](CHANGELOG.md) · [贡献指南](CONTRIBUTING.md) · [隐私与安全](SECURITY.md) · [MIT](LICENSE)

**[v0.1.5](https://github.com/liancheng2020/throne-monitor/releases/tag/v0.1.5) · macOS 14+ · Apple Silicon / Intel**

原生 macOS 菜单栏工具：查看全机网速、Throne 代理用量、节点占比和应用排行。数据只保留在本机，不需要管理员权限或第三方服务。

![代理流量与应用排行，模拟数据](docs/screenshots/analytics-light.png)

## 安装

1. [下载通用安装包（DMG）](https://github.com/liancheng2020/throne-monitor/releases/download/v0.1.5/ThroneMonitor-0.1.5-universal-adhoc.dmg)，无需安装 Xcode。
2. 打开 DMG，将 Throne Monitor 拖入「应用程序」，然后推出磁盘。
3. 从「应用程序」启动，在菜单栏查看网速和流量。

**升级**：先退出旧版，再覆盖安装。原有偏好和数据库路径保留，可在设置底部核对版本号。

**安全提示**

- **签名状态**：本版采用 ad-hoc 签名，未经 Developer ID 签名或 Apple 公证。
- **首次启动被拦截**：仅在确认来源可信且校验通过后，前往「系统设置 → 隐私与安全性」，选择[「仍要打开」](https://support.apple.com/zh-cn/102445)。
- **安全警告**：校验失败或 macOS 提示应用已损坏、含恶意软件时，请停止安装，不要关闭系统安全保护。

<details>
<summary>校验下载文件（可选，建议安装前执行）</summary>

`.dmg.sha256` 是校验文件，不是安装包。从[同一版本的 Assets](https://github.com/liancheng2020/throne-monitor/releases/tag/v0.1.5) 下载它，与 DMG 放在同一目录，保留原文件名。在该目录打开终端并运行：

```bash
shasum -a 256 -c ThroneMonitor-0.1.5-universal-adhoc.dmg.sha256
```

输出 `OK` 表示文件与校验值一致，不代表开发者身份已验证。

</details>

## 试用演示

需要支持 Swift 6 的 Xcode。在仓库根目录运行：

```bash
swift run ThroneMonitor --demo
```

演示使用模拟数据，不连接 Throne、不读取真实网速或代理状态，也不修改登录项和已保存偏好；退出后不保留演示数据。

<details>
<summary>更多截图</summary>

<img src="docs/screenshots/quick-panel-light.png" width="315" alt="浅色快捷面板，模拟数据">
<img src="docs/screenshots/quick-panel-dark.png" width="315" alt="深色快捷面板，模拟数据">
<img src="docs/screenshots/settings-light.png" width="460" alt="设置页，演示模式">

![深色趋势图，模拟数据](docs/screenshots/analytics-dark.png)

</details>

## 使用本机数据

- 默认数据库：`~/Library/Preferences/Throne/config/throne_stats.db`
- 路径不同：在「设置 → 数据源」选择文件，点击「检测连接」预检，再点「应用路径」保存。检测或切换失败不会替换原配置。
- 自定义范围包含首尾日期，最晚选今天。超过 31 天按天展示趋势。
- 无代理统计时仍可查看全机网速。

源码构建：

```bash
bash scripts/build-app.sh
open .build/apps.noindex/local/ThroneMonitor.app
```

生成双架构 DMG：`bash scripts/package-dmg.sh`。发布流程见[发布指南](docs/RELEASE.md)。

<details>
<summary>数据口径与限制</summary>

- **全机网速**：物理网卡计数差，不代表代理专用速率；休眠唤醒或网卡切换会重置采样基线。
- **代理分钟均值**：最近有效分钟总量除以 60；仅有直连时显示零，超过 3 分钟只作历史参考。
- **代理总量/趋势/节点**：只读查询 `config_traffic_hour` 和 `config_traffic_minute`，排除 Direct；内置 ID `-101` 或协议 `direct` 视为直连，仅协议为空时按名称兜底。
- **应用排行**：来自 `app_traffic_*`，是独立维度，不与节点总量相加。
- **单位**：默认 KB / MB / GB（1000 进制），可选 KiB / MiB / GiB（1024 进制），速率遵循同一进制。

时间窗口左闭右开。统计依赖 Throne 将分钟记录归档到小时表；不同版本的库结构或归档策略可能不兼容。SQLite 使用只读事务快照并兼容 WAL，已归档整小时无法拆分到分钟或非整点时区的日界线。数值不等同于服务商账单。

</details>

<details>
<summary>验证与排障</summary>

无需真实数据库：

```bash
swift test
bash scripts/reconcile.sh --synthetic
```

核对本机用量：

```bash
bash scripts/reconcile.sh --mode dynamic
bash scripts/reconcile.sh --from 2026-01-01 --to 2026-01-08 --granularity day
```

- `0`：核对一致且有有效样本。
- `1`：发生错误或数据不一致。
- `2`：所有窗口都缺少有效样本。
- 对账会检查权限和数据库结构；不要修改源库或单独移动活动数据库的 WAL 文件，发生新写入时改用已结束的时间段复测。
- 截图脚本需要图形会话和屏幕录制权限：`bash scripts/capture-screenshots.sh`。
- 默认对账不输出节点、端点、进程或网卡详情，请勿公开真实对账输出、订阅信息、路径或数据库。

</details>

## 参与项目

欢迎提交脱敏问题与 PR，详见[贡献指南](CONTRIBUTING.md)。源代码按 [MIT License](LICENSE) 授权，版权归 Throne Monitor contributors。
