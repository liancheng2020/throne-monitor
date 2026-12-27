# 参与 Throne Monitor

欢迎用中文或英文提交 Issue 和 PR。请确保你有权按 [MIT 许可证](LICENSE) 提供贡献。版本发布见[发布指南](docs/RELEASE.md)。

## 开发与验证

在 macOS 14+ 上安装支持 Swift 6 的 Xcode。在仓库根目录运行以下命令，退出演示后继续测试：

```bash
swift run ThroneMonitor --demo
swift test
bash scripts/reconcile.sh --synthetic
bash scripts/build-app.sh
codesign --verify --strict .build/apps.noindex/local/ThroneMonitor.app
git diff --check
```

- **统计改动**：用临时 SQLite 库复现问题，核对总量、趋势、节点、直连和应用排行。禁止写入用户数据库或修改表结构。
- **界面改动**：检查浅色与深色模式、紧凑单位、无数据和连接失败状态。更新演示图可运行 `bash scripts/capture-screenshots.sh`，需图形会话和录屏权限。

## 提交前

- **更新日志**：将用户可见的变化及必要的迁移步骤写入 [CHANGELOG.md](CHANGELOG.md) 的 `[Unreleased]`，沿用现有分类，不保留空项。
- **隐私检查**：检查 `git diff --cached` 和截图，不提交数据库、WAL、日志、个人路径、真实流量数据或凭据。敏感问题按[安全说明](SECURITY.md)私下报告。
- **PR 说明**：写明原因、影响范围、验证命令和未验证项。
