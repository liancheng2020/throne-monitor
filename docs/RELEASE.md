# macOS 发布指南

## 本地验证

使用 macOS 14+、Xcode 和 Swift 6。默认流程不上传应用，也不需要真实 Throne 数据。请在同一工作目录串行执行：

```bash
swift test
bash scripts/reconcile.sh --synthetic
bash scripts/package-dmg.sh
bash scripts/test-release.sh
```

- 本机构建仍用 `bash scripts/build-app.sh`。分发脚本使用独立的双架构构建目录，合并、去除调试信息并签名。磁盘镜像只装入应用和指向 Applications 的链接。
- 打包时会只读挂载、复制应用至临时目录、卸载，再校验应用版本、架构、签名、图标和许可证。不会修改已安装的应用。成功后在 `build/release/` 生成 `ThroneMonitor-X.Y.Z-universal-adhoc.dmg` 和同名 `.sha256`。只使用本次成功输出的文件，不要批量上传目录。
- 在已安装 Rosetta 的 Apple Silicon 桌面会话中，可用 `SMOKE_DEMO=1 bash scripts/package-dmg.sh` 替代普通打包，验证两种架构都能打开演示窗口。它不代替 Intel 真机、干净系统及下载后首次启动测试。
- `adhoc` 仅供本机开发测试。校验和只能核对文件内容，不能证明开发者身份。

## 正式包

由维护者在对应发布提交的干净工作区执行。先在钥匙串中配置 Developer ID Application 证书及私钥、`notarytool` 凭据配置。不要将密码、令牌、私钥或带敏感信息的输出写入仓库。参考 [Apple 公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)。

以下命令会使用时间戳服务并将签名 DMG 提交给 Apple，仅在授权发布时执行：

```bash
DEVELOPER_ID_APPLICATION='Developer ID Application: 姓名或组织 (TEAMID)' \
NOTARY_PROFILE='本机钥匙串配置名' \
bash scripts/package-dmg.sh --notarize
```

脚本启用 Hardened Runtime，分别签名应用和 DMG，等待公证通过，再装订、验证票据，执行 Gatekeeper 检查并计算最终 SHA-256。任何一步失败都不能把旧文件当成本次正式包。超时不代表 Apple 已停止处理；先用 `xcrun notarytool history --keychain-profile 配置名` 查询状态，再决定是否重试。

## GitHub Release

1. 按[贡献指南](../CONTRIBUTING.md)同步版本、构建号、README 示例和更新日志。准备发布时，先将本版内容从 Unreleased 移到带发布日期的版本标题下；不要为开发中的版本预填发布日期。
2. 在本地完成上述测试，用 `bash scripts/release-notes.sh vX.Y.Z` 预览草稿。确认仅包含当版条目，并核对文件名和校验和。将版本提交合入主分支，等待 CI 通过。
3. 经授权推送对应标签后，[工作流](../.github/workflows/release.yml)才会创建草稿，默认附加 CI 构建的 **adhoc 测试包**。它不会自动公开发布，也不会使用维护者的 Apple 凭据。
4. 正式分发前，从草稿移除两个 adhoc 附件，换成同一提交的 `notarized` DMG 和对应校验文件，并同步替换正文中的签名说明和 SHA-256。没有公证条件时建议仅发布源码，移除测试附件和对应校验值，明确说明没有正式安装包。
5. 从草稿重新下载，在独立环境核对校验和、拖拽安装、首次启动、覆盖升级及菜单栏入口。记录实测系统和架构，确认无个人数据后手动发布。
