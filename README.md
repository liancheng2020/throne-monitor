# Throne Monitor v0.1.1

原生 macOS 本地代理流量监控工具（Swift 6 + SwiftUI + MenuBarExtra + Swift Charts + SQLite3 只读访问），用于实时查看全机物理网卡网速，并与本地 Throne SQLite 统计数据库对账展示代理流量、节点分布与应用消耗排行。

## 环境要求

- macOS 14.0 及以上（本机验证环境：macOS 26.6.2 arm64 / Xcode 27.3 / Swift 6.4.4 / SQLite 3.51.0）
- 本地 Throne 统计数据库（默认路径：`~/Library/Preferences/Throne/config/throne_stats.db`）
- 无需 root 权限，无需 Electron 或额外后台常驻守护进程

## 数据来源与统计口径（实机复核）

1. **SQLite 只读事务访问**：
   - 使用 `SQLITE_OPEN_READONLY | SQLITE_OPEN_URI` 配合 `file:<path>?mode=ro`、`PRAGMA query_only = ON` 与 `PRAGMA busy_timeout = 1500`，并在单个 `BEGIN DEFERRED` 快照事务内执行查询。
   - 兼容 WAL 模式，绝不修改、迁移或锁定源库。
2. **分钟向小时归档边界（防重复与防遗漏）**：
   - 实机复核 `throne_stats.db` 归档行为证实：Throne 按约 48 小时滚动窗口，将旧分钟记录增量累加（additive upsert）到 `*_hour` 表并删除已归档的 `*_minute` 行（例：`2026-12-24 17:00:00` 在 17:59 归档前，`config_traffic_hour` 含 17:00~17:58 共 `11,581,614 / 382,828,912`，`config_traffic_minute` 含 17:59 共 `144,543 / 537,357`；归档后 `config_traffic_hour` 精确增长为 `11,726,157 / 383,366,269`，`17:59` 从分钟表移除）。
   - 因此 `*_hour` 与 `*_minute` 在同一事务快照中构成**严格不相交分区**，通过 `UNION ALL` 合并求和即可保证任意时间窗口（含半归档边界小时）零重复、零遗漏。
3. **维度隔离、Direct 排除与实时网速区分**：
   - **代理总量口径**：仅统计代理节点流量（`config_traffic_hour` + `config_traffic_minute`），统一排除 Direct 直连记录（判定规则：`profile_id = -101`、或 `type = 'direct'`、或仅在 `type` 为空时 `name = 'Direct'`；具有明确代理协议类型如 `xrayvless`、`shadowsocks`、`custom` 的节点即使命名为 `Direct` 也不会被误排除），覆盖总量、趋势、节点排行、占比、分钟均值与独立对账脚本；应用表（`app_traffic_*`）作为独立分析维度展示，绝不与节点总量相加。
   - **全机实时网速 vs 代理速率**：实机核查确认 `ThroneCore` 以 `root` 运行且未开放非特权本地实时统计 API。顶部菜单栏实时网速通过 `sysctl(NET_RT_IFLIST2)` 采集全机活跃物理网卡（过滤 `lo0`、`utun*`、`awdl*`、`bridge*` 等虚拟/回环接口）速率，并在 UI 中明确标注「全机物理网卡 · 非代理单独速率」；代理速率降级为 SQLite 分钟均值，以最近已记录的有效分钟为准并带 3 分钟时效校验（若最新分钟仅含直连记录则显示该分钟代理流量为零，不沿用更早的非零代理速率），严格区分「有效近期速率 / 近期零代理流量 / 已过期历史记录（不作当前速率）/ 不可用」。
   - **单位**：默认按 1000 进制自动显示 `KB / MB / GB / TB`，可在「设置 → 通用与显示 → 流量与速率单位」切换为 1024 进制 `KiB / MiB / GiB / TiB`。速率使用同一进制，升级保留已保存的选择。
   - **非整点时区**：按天聚合保留分钟级精确时间戳，避免 UTC+5:30 等非整点时区跨日遗漏；若窗口涉及按 UTC 整点归档的 `config_traffic_hour` 数据，界面明确提示无法按半点/刻钟拆分该归档小时桶。

## 项目结构

```text
throne-monitor/
├── Package.swift
├── README.md
├── Sources/
│   ├── ThroneMonitorCore/
│   │   ├── Models/TrafficModels.swift          # 单位换算、时间窗口、数据结构
│   │   ├── Database/ThroneStatsRepository.swift # SQLite 只读 WAL 快照查询与归档合并
│   │   ├── Services/NetworkSpeedMonitor.swift   # 物理网卡计数器采样与重置/休眠处理
│   │   ├── Services/SystemStatusMonitor.swift   # 系统代理检测、Throne 进程检测、图标与登录项
│   │   ├── Settings/AppSettings.swift           # UserDefaults 本地配置持久化
│   │   └── State/MonitorViewModel.swift         # 定时调度、休眠/跨日监听与视图状态
│   ├── ThroneMonitor/
│   │   ├── ThroneMonitorApp.swift               # MenuBarExtra、统计窗口与设置窗口入口
│   │   └── Views/
│   │       ├── ThemeAndComponents.swift         # 统一色板、状态徽章、异常横幅、占比条
│   │       ├── QuickPanelView.swift             # 菜单栏快捷面板（实时趋势、摘要、今日 TOP 5）
│   │       ├── AnalyticsWindowView.swift        # 独立统计窗口（KPI、Swift Charts、排行）
│   │       └── SettingsView.swift               # 通用显示与数据库路径/连接检测设置
│   └── ThroneMonitorAudit/
│       └── main.swift                           # 独立数据对账 CLI（固定窗口验证）
├── Tests/
│   └── ThroneMonitorTests/ThroneMonitorTests.swift
└── scripts/
    ├── build-app.sh                             # 构建并签名 build/ThroneMonitor.app
    ├── reconcile.sh                             # 独立 sqlite3 对账验证脚本
    ├── soak-test.sh                             # 10 分钟连续运行性能与稳定性采样
    └── capture-screenshots.sh                   # 浅/深色窗口实机截图脚本
```

## 构建、测试与运行命令

```bash
cd ~/Downloads/codex-project/throne-monitor

# 1. 运行自动化单元测试
swift test

# 2. 构建独立 macOS 应用包（产出 build/ThroneMonitor.app）
chmod +x scripts/*.sh
./scripts/build-app.sh

# 3. 启动应用（常驻顶部菜单栏）
open build/ThroneMonitor.app

# 4. SQLite 独立对账（动态历史窗口 + 固定回归样例 + 节点分类验证；支持自定义日期）
./scripts/reconcile.sh
# 自定义窗口默认单独执行；可加 --mode all 合并预设窗口，不能与 dynamic / fixed 混用。
./scripts/reconcile.sh --from 2026-12-19 --to 2026-12-26 --granularity day
./scripts/reconcile.sh --synthetic

# 5. 捕获浅色 / 深色界面截图（输出至 docs/screenshots/）
./scripts/capture-screenshots.sh

# 6. 分场景资源占用采样（菜单关闭 / 快捷面板打开 / 统计窗口打开）及 10 分钟稳定性测试
./scripts/soak-test.sh --scenario all --duration 60 --interval 15 --out docs/scenario-metrics.csv
./scripts/soak-test.sh --scenario menu-closed --duration 600 --interval 30 --out docs/soak-metrics.csv
```

## 隐私与安全边界

- 仅以只读方式读取本地 `throne_stats.db`，不写入、不修改 Throne 任何配置文件或系统代理设置。
- 明确不查询 `config_meta.server_address`，不读取订阅密钥，不抓包、不解密流量、不发起任何网络上传。
- 菜单关闭后暂停趋势图 UI 更新；休眠唤醒与网络切换自动重置网卡计数器基线，防止异常尖峰。

## v0.1 范围限制

- 不包含套餐配额管理、异常预警、消耗预测、云同步及 AI 分析。
- 因 Throne 未暴露非特权本地实时速率接口，代理速率以 SQLite 分钟级统计展示；菜单栏 1 秒级实时网速为全机物理网卡速率。
