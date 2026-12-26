# 隐私与安全

Throne Monitor 是非官方本地工具。默认模式读取用户选定的 Throne 统计库、物理网卡计数、系统代理配置、Throne 运行状态及登录项状态。应用名、路径、节点名和用量可能暴露个人活动。仅使用自己信任的统计库。

- SQLite 文件连接使用只读模式和查询事务。Throne 自身仍可能写入；WAL 协调依赖目录权限。项目不读取节点服务器地址或订阅密钥，不解密流量，不修改系统代理，不上传统计数据。
- 显示偏好和数据库路径保存在本机 UserDefaults。只有用户明确切换登录启动时才向系统申请变更登录项。
- 演示模式仅使用内存中的模拟记录，不采集实际网速、运行状态和代理端点，不继承常规设置。退出后演示记录不保存。
- 对账默认隐藏节点名、协议及系统网络诊断。真实数据的时间、用量、节点 ID、错误路径和详细诊断仍可能敏感。勿公开 `--diagnostics` 输出、真实数据库、订阅链接、证书或未经检查的截图。

## 报告问题

一般问题请通过合成样例或脱敏步骤复现。涉及隐私泄露或安全缺陷时，请优先使用 GitHub 仓库 **Security → Report a vulnerability**（若已启用）。如该入口不可用，仅在公开 Issue 请求维护者提供私密渠道，不要公开细节或凭据。

Please report sensitive issues privately via GitHub Security if available. Otherwise request a private contact without posting details. Never attach real traffic databases or credentials.
