# GitLabMenu

常驻 macOS 菜单栏的 GitLab 助手 —— 多实例配置 + 批量 clone + 发布/CI 监控。

仅个人使用。需 macOS 13+,/usr/bin/git 可用。

## Build

```bash
brew install xcodegen
cd gitlab-menu
xcodegen generate
open GitLabMenu.xcodeproj
```

Xcode 中选 GitLabMenu scheme → Cmd+R 运行。菜单栏会出现 icon。

## 首次启动

1. 点菜单栏 icon → "⚙ 打开设置…" → "实例" Tab → "+ 新增"
2. 填名称、Base URL(如 https://gitlab.com)、PAT(scope=`read_api` + `read_repository`)
3. 点 "验证 PAT" 应显示 ✓ <username>
4. 保存后回到 Popover → "📋 打开项目列表…" 即可看到该实例下你能访问的全部项目

## macOS Gatekeeper

本地自签名 App 首次运行会被 macOS 拦截。打开后按提示:
- 系统设置 → 隐私与安全 → 允许"GitLabMenu"打开

## 数据存储

- 配置:`~/Library/Application Support/GitLabMenu/config.json`(0600)
- PAT:macOS Keychain,service = `GitLabMenu`
- 操作日志:不持久化(仅本次会话内存)
