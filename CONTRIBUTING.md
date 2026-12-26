# 参与 Throne Monitor

项目是独立的 macOS 工具，不隶属于 Throne。欢迎以中文或英文提交 Issue 和 PR。提交代码即表示有权按本项目的 [MIT 许可证](LICENSE) 提供该贡献。

## 开发与验证

在 macOS 14+ 上安装支持 Swift 6 的 Xcode，从仓库根目录运行：

```bash
swift run ThroneMonitor --demo
swift test
bash scripts/reconcile.sh --synthetic
bash scripts/build-app.sh
codesign --verify --strict build/ThroneMonitor.app
git diff --check
```

- 修复统计问题时，先在临时 SQLite 测试库构造反例，再核对窗口总量、趋势、节点、直连和应用维度。不得向用户数据库写入或迁移表结构。
- UI 改动需检查浅色和深色、紧凑单位、无数据或连接失败。运行 `bash scripts/capture-screenshots.sh` 生成演示图，需要图形会话和屏幕录制权限；提交前人工检查画面。
- 官方 CI 只运行单测、合成对账和本地应用构建，不需要真实数据库、签名证书或网络代理。真实库对账和性能压测是可选本机验证，不要上传原始输出。
- 提交前检查 `git diff --cached`。不要提交数据库及其 WAL、日志、个人路径、采样 CSV、私钥、签名凭据或真实流量截图。
- PR 请说明变更原因、影响范围、验证命令和未验证项。涉及敏感信息时遵循 [安全说明](SECURITY.md)。
