# Tsubasa-X（土拨鼠 X）

**一台 VPS，一个 Tsubasa 节点，电脑和手机各用自己的配置。** 在 SSH 终端输入 `tbsx` 就能管理设备，不需要 Web 面板。

[![Version](https://img.shields.io/badge/version-0.2.0--beta.2-orange?style=flat-square)](https://github.com/Drsakura/tsubasa-x)
[![Core](https://img.shields.io/badge/core-Tsubasa%20310.34-0f9d58?style=flat-square)](https://github.com/AFK-in-RL/tsubasa/releases/tag/v310.34)
[![Client](https://img.shields.io/badge/client-yamabiko%20310.34-0f9d58?style=flat-square)](https://github.com/AFK-in-RL/yamabiko/releases/tag/v310.34)
[![Android](https://img.shields.io/badge/Android-Marmot%202.9.28-0f9d58?style=flat-square)](https://github.com/jidori0527/marmot-android/releases/tag/v2.9.28)
[![Linux](https://img.shields.io/badge/platform-Linux-blue?style=flat-square)](#环境要求与边界)

> [协议与服务端](https://github.com/AFK-in-RL/tsubasa) · [官方桌面客户端](https://github.com/AFK-in-RL/yamabiko) · [土拨鼠 X 项目](https://github.com/Drsakura/tsubasa-x)

> [!WARNING]
> **破坏性更新：Wire v1 → Wire v2，部分第三方客户端可能无法使用。**
>
> 新装默认使用 Tsubasa **310.34**。300/301 系列客户端和仍使用 Wire v1 的第三方客户端**无法连接**。重新导入节点不能解决协议不兼容。如果还有设备未适配，请暂缓切换核心。
>
> **310.29 → 310.34 不属于破坏性更新。** 两者均为 [Wire v2](https://github.com/AFK-in-RL/tsubasa/releases/tag/v310.34)，已能使用的设备无需重新导入。只更新 `tbsx` 不会切换核心；切换核心会短暂断线。

当前主分支是 **v0.2.0-beta.2 测试版**，尚未完成公网实机验收。建议使用测试 VPS，保留快照和独立控制台。

## 三步开始

### 1. 在 VPS 上安装

在测试 VPS 的 **root SSH 终端**粘贴以下命令。它会下载固定版本的安装脚本，校验 SHA-256 后再运行：

```sh
(
  file=$(mktemp) || exit 1
  trap 'rm -f "$file"' EXIT
  url=https://raw.githubusercontent.com/Drsakura/tsubasa-x/dc0071669d516e6cceea0edb1df3f98b24cb6167/install.sh
  if command -v curl >/dev/null; then curl -fsSL "$url" -o "$file"; else wget -O "$file" "$url"; fi &&
  echo "13f2be53def59ebe4e55957bd85d3d54f8365e4289ccf742d434486699a994e5  $file" | sha256sum -c - &&
  sh "$file"
)
```

需要 `curl` 或 `wget`，以及 `sha256sum`。也可以先[查看安装脚本](https://github.com/Drsakura/tsubasa-x/blob/dc0071669d516e6cceea0edb1df3f98b24cb6167/install.sh)。安装器会下载并校验官方核心，不需要 pip。

按提示填写公网 IPv4 或域名、节点备注、UDP 端口或端口段。回车默认 **4 个连续 UDP 端口、完整配置 4 路并发、下行不限速**。只有一个可用端口也可以填单端口。最后在云厂商安全组放行实际分配的 UDP 端口。

### 2. 让第一台电脑连上

安装完成会创建**默认设备 01**。在导入提示中选 `1`，或执行 `tbsx link --device 01`，只复制 `tsubasa://` 开头的整行。

下载并解压 [yamabiko 310.34 Windows x64](https://github.com/AFK-in-RL/yamabiko/releases/download/v310.34/yamabiko-310.34-windows-amd64.zip)。**已内置 Wintun**，打开 `yamabiko_gui.exe`，首次启动粘贴链接，按提示授权网卡模式。不要同时开启另一个接管默认路由的 TUN。

**要直接使用 4 路或自定义的并发路数？** 官方首次粘贴链接会读入网卡地址，但默认只开 1 路。可在客户端调整，也可在安装后选 `3`、主菜单选 `2 → 4` 或执行下面的命令导出完整配置：

```sh
tbsx config --device 01 --out /root/pc.toml
```

将导出的配置安全传到电脑，备份已有配置后放到官方客户端旁，命名为 `yamabiko.toml`。如使用自定义启动入口，先确认它读取的是这份配置。

启动后测试网页和 DNS，再看 `tbsx device list`。在线表示核心有活跃会话，不保证每个网站都可访问。

### 3. 再加一台设备

输入 `tbsx`，选择 **2 设备管理与分享 → 1 添加设备**，填入备注，如「我的手机」。脚本分配独立密码和网卡地址。把**新设备自己的链接**粘贴到 [Marmot Android 2.9.28（第三方）](https://github.com/jidori0527/marmot-android/releases/tag/v2.9.28)，别把电脑配置复制给手机。

```sh
tbsx device add --name '我的手机'
tbsx device list
tbsx link --device 02
```

编号以设备列表为准。Marmot 2.9.28 支持 Wire v2，链接导入最多 8 路。可在节点编辑页核对内网地址，第二台设备通常是 `10.9.0.3/24`。

## 菜单与日常管理

```text
1  节点管理         创建、编辑、启停、自启、日志、删除
2  设备管理与分享   设备、流量、链接、二维码、完整配置
3  系统 TCP 设置    状态、系统自带 BBR + FQ、还原
4  检查更新         检查版本、脚本和核心分别更新、回滚
5  更多操作         备份、恢复、诊断、防火墙、卸载
0  退出脚本
```

回车刷新，子菜单按 `0` 返回。窄屏可用 `[` 和 `]` 翻页。有多台设备时，导出内容必须选设备，防止分享错密码。

| 想做什么 | 命令 |
| --- | --- |
| 查看节点 / 运行状态 | `tbsx info` / `tbsx status` |
| 修改备注、域名、端口、并发路径、共享下行上限 | `tbsx edit 01` |
| 启动、停止、重启 | `tbsx start 01` / `tbsx stop 01` / `tbsx restart 01` |
| 实时日志 | `tbsx log 01` |
| 查看设备状态和本次运行上下行流量 | `tbsx device list` |
| 修改设备备注 | `tbsx device rename 02 --name '平板'` |
| 停用 / 启用 | `tbsx device disable 02` / `tbsx device enable 02` |
| 重置单台设备密码 / 删除 | `tbsx device reset 02` / `tbsx device del 02` |
| 分享链接 / 二维码 | `tbsx link --device 02` / `tbsx qr --device 02` |
| 检查本机服务、网卡和转发规则 | `tbsx doctor` / `tbsx firewall check` |
| 仅补回缺失的托管规则 | `tbsx firewall fix` |
| 私密备份 / 恢复缺失的节点（310.29 和 310.34 备份互通） | `tbsx backup` / `tbsx restore <备份文件>` |
| 检查发布版本 | `tbsx check-update` |

设备变更使用上游的[设备热更新机制](https://github.com/AFK-in-RL/tsubasa/blob/v310.34/docs/how-it-works.md#L809-L835)，不主动重启节点。删除、停用、重置会断开目标设备；至少保留一条记录，最后一台也可停用。统计来自核心当前设备会话与计数，核心重启清零，删除设备后不保留其流量，不用于计费。

## 分享链接还是完整配置？

每台设备只用一条专属链接。链接与二维码同时包含官方 `ip` 和 Marmot `tun`，两者指向同一设备地址。**首次导入请重新从 Beta.2 获取链接**，不要用缺少 `ip` 的旧链接初始化 yamabiko，否则客户端可能随机分配地址。

| 使用场景 | 建议 |
| --- | --- |
| yamabiko 310.34 首次启动 | 直接粘贴链接；默认 1 路，FEC 开。要精确匹配路数或关闭 FEC，使用完整 TOML。 |
| yamabiko 310.29 或已有配置 | 用完整 TOML，或核对网卡地址、FEC 和路径后再追加。已有配置不会按链接自动切换网卡地址。 |
| Marmot Android 2.9.28 | 粘贴该设备链接，可读取地址、并发路数（1–8）和 FEC；省电模式可能覆盖设置。 |

已正确设置网卡的电脑，打开 yamabiko 的 **设置 → 表单 → 服务器 → 用链接添加**，粘贴 `tsubasa://` 整行，点「添加」，再点右上角「保存」，按提示重启核心。修改密码后替换原条目，不要重复添加同名节点。`nodes` 优先于 `exits`。

![yamabiko 添加链接与保存位置示意，截图来自 300.07，仅作界面参考](docs/import.png)

二维码依赖 `qrencode`。完整配置、分享链接、二维码和历史备份都含密钥，勿公开或粘贴进工单。

## 常见问题

**端口数量和并发路数是一回事吗？** 不是。端口是服务器监听范围（1–64 个连续端口）；`paths` 是客户端并发路径（1–16）。更改并发不会重启服务端，需同步客户端配置后才生效。更换端口会重启运行中的节点，还需同步云安全组。

**要不要开启 BBRv3？** 不必。系统 BBR 影响 TCP，不直接控制 UDP 隧道。安装默认不修改 TCP，不换内核、不重启 VPS。可在菜单 3 查看、启用已有的系统 BBR + FQ 或还原本工具托管的设置。

**为什么版本提示显示「暂无匹配发布」？** 检查的是 GitHub Releases，不是开发分支。菜单 `4 → 1` 手动刷新，首页缓存 24 小时。没有匹配发布、校验失败或接口不可用时不会自动安装。脚本更新只接受本项目版本标签对应且有 GitHub SHA-256 摘要的 `tbsx.py` 附件；核心仅支持管理器内已核验的目标版本。

## 环境要求与边界

- Debian / Ubuntu（systemd）或 Alpine（OpenRC），amd64 / arm64，root，Python 3.10+，可用的 `/dev/net/tun`，单一 IPv4 默认出口，iptables 或 iptables-nft。独立 nftables 或 firewalld 管理规则时会拒绝自动接管。不要为安装关闭防火墙。
- 一机一节点，最多 64 条设备记录（含停用设备）。新装使用 `10.9.0.0/24`，与现有路由冲突时中止。服务端通过私有 Unix Socket 管理，默认不开放公网控制端口。仅适合自有、可信设备，不是多租户隔离平台。
- 管理数据在 `/etc/tsubasa-x/`，服务端配置与设备表由脚本生成。手动改动后会拒绝覆盖。转发和 NAT 按启用设备的单地址维护；停止只清理本工具登记的规则。
- 管理器独立于上游。核心和客户端遵循 [PolyForm Noncommercial 1.0.0](https://github.com/AFK-in-RL/tsubasa/blob/v310.34/LICENSE)，仅用于获授权的非商业网络。

<details>
<summary>批量安装与维护者验证</summary>

```sh
sh install.sh --accept-rc --host hk.example.org --name '香港' --port 15300-15303 --paths 4 --rate 0
```

`--install-only` 只装管理器和核心；`--archive` 指定离线官方核心压缩包，仍须校验摘要。`--accept-rc` 代表明确接受测试版。修改脚本后运行：

```sh
python3 -B -m unittest -q
python3 -B build.py
sh -n install.sh
```

完整测试步骤及回滚边界见 [实机验收清单](CHECKLIST.md)。
</details>
