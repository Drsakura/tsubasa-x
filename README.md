# Tsubasa-X（土拨鼠 X）

[![Version](https://img.shields.io/badge/version-0.2.0--beta.3-orange?style=flat-square)](https://github.com/Drsakura/tsubasa-x)
[![Core](https://img.shields.io/badge/core-Tsubasa%20310.34-0f9d58?style=flat-square)](https://github.com/AFK-in-RL/tsubasa/releases/tag/v310.34)
[![Windows](https://img.shields.io/badge/Windows-yamabiko%20310.34-blue?style=flat-square)](https://github.com/AFK-in-RL/yamabiko/releases/tag/v310.34)
[![Android](https://img.shields.io/badge/Android-Marmot%202.9.28-0f9d58?style=flat-square)](https://github.com/jidori0527/marmot-android/releases/tag/v2.9.28)

一台 VPS，一个节点，多台设备同时用。安装后所有设置都在 `tbsx` 中文菜单里完成。

## 一键安装

在 VPS 的 **root SSH 终端**粘贴这一行：

```sh
curl -fsSL https://raw.githubusercontent.com/Drsakura/tsubasa-x/main/install.sh | sh
```

装完自动进入菜单，以后输入 **`tbsx`** 即可打开。

> [!WARNING]
> **破坏性更新：Wire v1 → v2。** 300/301 系列和未适配 Wire v2 的第三方客户端无法连接。310.29 与 310.34 互通。

## 开始使用

1. **选 1 创建节点**：确认公网地址，其他选项可直接回车。按提示在云安全组放行 UDP 端口。
2. **选 2 设备管理与分享**：获取第一台设备的链接。手机和电脑同时用时，选择「添加设备」，每台设备用自己的链接。

端口、并发和限速随时可在「节点管理」里修改。分享链接和二维码含密码，请勿公开。

## 客户端下载

- **Windows**：[官方 yamabiko 310.34](https://github.com/AFK-in-RL/yamabiko/releases/download/v310.34/yamabiko-310.34-windows-amd64.zip) · 解压后打开图形界面，首次启动粘贴链接。要使用菜单指定的并发路数，请在「设备管理与分享」选「导出完整配置」。
- **Android**：[第三方 Marmot 2.9.28](https://github.com/jidori0527/marmot-android/releases/tag/v2.9.28) · 在节点页导入手机专属链接。

## 时钟与连接排查

当前核心要求两端时间差不超过 120 秒。若出现“服务正常但握手超时”，可在 `tbsx` 菜单的 **更多操作 → 7 时间同步 / 8 连接排查** 中检查，或直接运行 `tbsx doctor`、`tbsx clock status`、`tbsx clock fix`、`tbsx debug`。

本地无可用时间偏差数值时，时钟诊断会向 `www.cloudflare.com`、`www.google.com`、`www.apple.com` 发起只读 HTTPS HEAD 估算误差（不发送任何节点或密钥信息）；追加 `--offline` 可关闭外部探测。校时操作不会重启节点或修改设备密钥。

---

测试版，适用于支持 TUN 的 Debian、Ubuntu 和 Alpine VPS（amd64 / arm64）。仅供获授权的非商业网络使用。

[Tsubasa 协议](https://github.com/AFK-in-RL/tsubasa) · [yamabiko 客户端](https://github.com/AFK-in-RL/yamabiko) · [安装脚本](install.sh) · [实机验收清单](CHECKLIST.md) · [上游许可](https://github.com/AFK-in-RL/tsubasa/blob/v310.34/LICENSE)
