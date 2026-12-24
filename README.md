# Tsubasa-X（土拨鼠 X）

[![Core](https://img.shields.io/badge/core-Tsubasa%20310.34-0f9d58?style=flat-square)](https://github.com/AFK-in-RL/tsubasa/releases/tag/v310.34)
[![Android](https://img.shields.io/badge/Android-Marmot%202.9.28-0f9d58?style=flat-square)](https://github.com/jidori0527/marmot-android/releases/tag/v2.9.28)
[![Windows](https://img.shields.io/badge/Windows-开发中-lightgrey?style=flat-square)](#推荐客户端)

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
2. **选 2 设备管理与分享**：选 2 直接获取分享链接。多台终端同时用时，选择「添加设备」，每台终端使用各自设备的链接。

端口、并发和限速随时可在「节点管理」里修改。分享链接、二维码和完整配置均含密码，请勿公开。

## 推荐客户端

- **Android**：[Marmot Android 2.9.28](https://github.com/jidori0527/marmot-android/releases/tag/v2.9.28) · 粘贴手机专属链接直接导入。
- **Windows**：Tsubasa-X Windows 客户端开发中，敬请期待（目前可临时使用 [yamabiko 310.34](https://github.com/AFK-in-RL/yamabiko/releases/download/v310.34/yamabiko-310.34-windows-amd64.zip)，解压后首次启动粘贴链接；如需保留菜单指定的并发路数，请导出完整 TOML）。

## 时钟与连接排查

当前核心要求两端时间差不超过 120 秒。若出现“服务正常但握手超时”，可在 `tbsx` 菜单的 **更多操作 → 7 时间同步 / 8 连接排查** 中检查，或直接运行 `tbsx doctor`、`tbsx clock status`、`tbsx clock fix`、`tbsx debug`。

本地无可用时间偏差数值时，时钟诊断会向 `www.cloudflare.com`、`www.google.com`、`www.apple.com` 发起只读 HTTPS HEAD 估算误差（不发送任何节点或密钥信息）；追加 `--offline` 可关闭外部探测。校时操作不会重启节点或修改设备密钥。

---

测试版，适用于支持 TUN 的 Debian、Ubuntu 和 Alpine VPS（amd64 / arm64）。仅供获授权的非商业网络使用。

底层协议来自上游 [AFK-in-RL/tsubasa](https://github.com/AFK-in-RL/tsubasa)（[PolyForm Noncommercial 1.0.0](https://github.com/AFK-in-RL/tsubasa/blob/v310.34/LICENSE)）。[安装脚本](install.sh) · [实机验收清单](CHECKLIST.md)

## Star History

[![Star History Chart](https://api.star-history.com/svg?repos=Drsakura/tsubasa-x&type=Date)](https://www.star-history.com/#Drsakura/tsubasa-x&Date)
