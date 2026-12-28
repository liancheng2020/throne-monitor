# macOS 发布指南

默认发布双架构 DMG，应用采用 ad-hoc 签名，未经 Developer ID 签名或 Apple 公证。GitHub Actions **只创建草稿，维护者验收后手动发布**。

## 1. 准备版本

- 在 `scripts/build-app.sh` 设置 `VERSION=X.Y.Z` 并递增 `BUILD_NUMBER`。同步中英文 README 的版本、下载链接和校验命令。
- 将 [更新日志](../CHANGELOG.md) 中本次交付的条目移到 `## [X.Y.Z] - YYYY-MM-DD` 下，填写发布日期，保留顶部的 `## [Unreleased]`。
- 选取 1 至 4 条更新，在每条末尾加 ` <!-- release -->`，作为草稿摘要。

## 2. 本地验证

按[开发环境要求](../CONTRIBUTING.md#开发与验证)配置，在仓库根目录依次执行：

```bash
swift test
bash scripts/reconcile.sh --synthetic
bash scripts/package-dmg.sh
bash scripts/test-release.sh
bash scripts/release-notes.sh vX.Y.Z
```

打包脚本会验证安装副本，将 DMG 和配套的 `.sha256` 写入 `build/release/`。在装有 Rosetta 的 Apple Silicon 桌面环境，可用 `SMOKE_DEMO=1 bash scripts/package-dmg.sh` 测试两种架构的演示窗口，不能替代真机验收。

## 3. 创建并验收草稿

1. 主分支 CI 通过后，经授权为该提交推送标签 `vX.Y.Z`。[发布工作流](../.github/workflows/release.yml)会生成草稿并附上 DMG 和校验文件。
2. 核对摘要、安装链接和签名说明。从草稿下载两个附件，在独立环境按 [README](../README.md#安装) 校验。测试首次启动、旧版覆盖安装后偏好与路径保留、设置页版本号。
3. 复测菜单栏：点击时间卡片、详情或设置后面板收起，重复操作复用窗口，Esc 仅关闭面板。检查浅深色和小屏下的滚动及底部按钮。
4. 记录系统版本和架构，确认公开内容已脱敏后手动发布。**校验失败或系统提示损坏、恶意软件时，停止发布并排查。**

**重建草稿**：仅限从未公开的版本。确认新提交通过 CI，备份并删除旧草稿，再更新标签并核对远端提交。已发布的标签不得移动，请递增版本号。

<details>
<summary>可选：Developer ID 签名与 Apple 公证</summary>

在钥匙串配置 Developer ID Application 证书、私钥和 [公证凭据](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)。以下命令会向 Apple 上传 DMG，仅在获授权后从发布提交的干净工作区执行，勿提交凭据：

```bash
DEVELOPER_ID_APPLICATION='Developer ID Application: 姓名或组织 (TEAMID)' \
NOTARY_PROFILE='本机钥匙串配置名' \
bash scripts/package-dmg.sh --notarize
```

- 超时后先用 `xcrun notarytool history --keychain-profile 配置名` 查询状态。失败时不得沿用旧包。
- 公证及 Gatekeeper 检查通过后，用本次生成的 `notarized` DMG 和校验文件成对替换草稿附件。同步 README 和草稿中的签名说明、下载链接与校验命令，重新验收。

</details>
