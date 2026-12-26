# 参与 Throne Monitor

项目是独立的 macOS 工具，不隶属于 Throne。欢迎以中文或英文提交 Issue 和 PR。提交代码即表示有权按本项目的 [MIT 许可证](LICENSE) 提供该贡献。

## 开发与验证

在 macOS 14+ 上安装支持 Swift 6 的 Xcode，从仓库根目录运行：

```bash
swift run ThroneMonitor --demo
swift test
bash scripts/reconcile.sh --synthetic
bash scripts/build-app.sh
codesign --verify --strict .build/apps.noindex/local/ThroneMonitor.app
git diff --check
```

- 本机和双架构应用分别生成在 `.build/apps.noindex/local/` 和 `.build/apps.noindex/universal/`。构建成功后自动清理旧路径下经验证的应用副本，不影响 `build/release/` 中的发布包。
- 修复统计问题时，先在临时 SQLite 测试库构造反例，再核对窗口总量、趋势、节点、直连和应用维度。不得向用户数据库写入或迁移表结构。
- UI 改动需检查浅色和深色、紧凑单位、无数据或连接失败。运行 `bash scripts/capture-screenshots.sh` 生成演示图，需要图形会话和屏幕录制权限；提交前人工检查画面。
- 官方 CI 运行单测、合成对账、本地应用构建、通用 DMG 与发布脚本检查，不需要真实数据库、Developer ID 证书或网络代理。真实库对账和性能压测是可选本机验证，不要上传原始输出。
- 提交前检查 `git diff --cached`。不要提交数据库及其 WAL、日志、个人路径、采样 CSV、私钥、签名凭据或真实流量截图。
- PR 请说明变更原因、影响范围、验证命令和未验证项。涉及敏感信息时遵循 [安全说明](SECURITY.md)。

## 更新日志与发布

日常开发将用户可见的变化写入 [CHANGELOG.md](CHANGELOG.md) 顶部的 `## [Unreleased]`。按需使用 `Added`、`Changed`、`Deprecated`、`Removed`、`Fixed`、`Security`，不保留空分类。描述影响和必要的迁移操作，不直接粘贴提交列表。

正式发布前逐项检查，签名、公证与草稿操作见[发布指南](docs/RELEASE.md)：

1. 确定版本 `X.Y.Z`，同步中英文 README 和 `scripts/build-app.sh` 的 `VERSION`，递增 `BUILD_NUMBER`。版本号不带 `v`，Git 标签统一为 `vX.Y.Z`。
2. 将本次变更移至 `## [X.Y.Z] - YYYY-MM-DD`，日期使用实际发布日期；在最上方保留空的 `## [Unreleased]`。未完成或未随本版交付的内容不写入该版本。
3. 执行上方验证，确认 CI 通过、构建产物版本正确、公开材料已脱敏。整理发布提交后，在该提交上创建对应标签，已发布的标签不要移动。
4. GitHub Release 标题使用 `Throne Monitor vX.Y.Z`，正文取该版本日志，补充系统要求、升级注意事项和已知限制。若提供安装包，注明支持的架构、签名与公证状态，并附实际文件的 SHA-256。
