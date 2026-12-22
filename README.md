# Tsubasa-X（土拨鼠 X）· `tbsx`

> 自建 Tsubasa 节点的一键部署与终端管理工具。
>
> **一台 VPS 一个节点，一条命令装好；以后用 `tbsx`，分享链接直接粘进 yamabiko 就能切换。**

**0.1.0-rc.6 · 非官方 Linux 测试版**

> **名字怎么记？** 项目正式名称仍是 **Tsubasa-X**，GitHub 仓库仍是 [`tsubasa-x`](https://github.com/Drsakura/tsubasa-x)。中文昵称叫 **土拨鼠 X**，命令行 `tbsx` 就是「土拨鼠 X」的拼音首字母。它只是方便记住和传播的中文叫法，不是上游官方名称。

## 它帮你做什么

- 在 Debian、Ubuntu、Alpine VPS 上一行命令安装 Tsubasa 服务端。
- 自动生成密码、配置网卡、放行 UDP 端口、开启转发和 NAT。
- 创建完节点直接给出 `tsubasa://` 分享链接，复制进 yamabiko 即可。
- 多台 VPS 的节点放在**同一份 yamabiko 配置**里，在客户端点击切换。
- 之后不用背命令：输入 `tbsx` 打开中文菜单。

## 3 分钟上手

### 1. 在 VPS 上粘贴安装命令

使用一台测试 VPS 的 **root SSH 终端**（Debian / Ubuntu / Alpine 都可以）：

```sh
wget -O- https://raw.githubusercontent.com/Drsakura/tsubasa-x/83d688ea62b9aa465ae06a205eba2bbb338b3fdf/install.sh | sh
```

如果提示 `wget: not found`，改用下面这一行：

```sh
curl -fsSL https://raw.githubusercontent.com/Drsakura/tsubasa-x/83d688ea62b9aa465ae06a205eba2bbb338b3fdf/install.sh | sh
```

> 安装脚本固定到上面的提交，SHA-256 为 `035a1c6409e808626d18f4f7b0a73dbcd604630bd9946c707a7724e00d8766b8`。它会修改 VPS 的网络规则；建议先读脚本，并保留 VPS 控制台或快照。

需要 root、可用的 `/dev/net/tun`，以及云厂商安全组放行 UDP 端口。脚本会在确认后自动安装缺失的 Python、网络工具和 CA 证书。

### 2. 跟着提示回车

安装向导会依次询问：

1. **是否安装缺失依赖**：默认 `Y`。
2. **服务器公网地址**：检测到公网 IPv4 时直接回车；否则填写不带端口的 IPv4 或域名。
3. **是否安装测试版**：输入 `y` 确认。也可以预先加 `--accept-rc` 跳过确认。
4. **是否检测 BBRv3**：默认只读检测；只有确认支持且你同意后才会改系统设置。不确定就回车跳过。
5. **节点备注和 UDP 端口**：备注可以直接回车；端口留空会自动找连续 8 个可用端口。

> 装完后，云安全组还要放行提示里显示的 UDP 端口或端口段；脚本只能管理 VPS 本机防火墙。

### 3. 拿到 yamabiko 导入内容

创建成功后会出现「导入 yamabiko」快捷菜单：

```text
  导入 yamabiko

  1  显示分享链接    已有统一配置，推荐
  2  显示二维码      需要 qrencode
  3  显示完整 TOML   首次使用，或尚未配置网卡
  0  返回主菜单      稍后也可选 8 / 9 / 7

  请选择 [回车跳过]：
```

- **第一次使用**：选 `3`，把完整 TOML 保存为客户端旁的 `yamabiko.toml`，或稍后执行 `tbsx config --out /root/yamabiko.toml`。
- **已经能用的 yamabiko**：选 `1`，复制以 `tsubasa://` 开头的整行，直接追加节点。
- 二维码需要 VPS 安装 `qrencode`，并且扫码工具认识这种链接；没有也可以直接选 `1`。

## 把链接加进 yamabiko

保持 yamabiko 核心运行，在 GUI 中按下面路径操作：

**设置 → 表单 → 服务器 → 用链接添加**

把 `tbsx link` 输出的完整 `tsubasa://` 链接粘进去；一次可以粘多行，每行一个节点。然后：

1. 点击弹窗里的 **添加**（此时只是暂存）。
2. 回到设置页，点击右上角的 **保存**。
3. 按提示重启核心。
4. 到 **运行** 页面切换节点。

![yamabiko 300.07：粘贴链接，点添加，再点右上角保存](docs/import.png)

**旧配置里有「共用一个密码的出口」？** 那是 `exits`。yamabiko 会优先使用新的 `nodes`，所以请先备份，并在「服务器」里把想保留的旧出口也添加为独立节点，确认列表后再保存。节点换密码时更新原条目，不要重复添加同名节点。

只追加链接的前提是：客户端使用网卡模式，全局保持 `tun-addr = "10.9.0.2/24"`、FEC 开启、TCP 走流、UDP 走包。链接本身不携带这些全局设置；旧 `10.90.x.x` 节点要先迁移，见下文。

## 日常操作

不用记很多命令，记住 `tbsx` 就能进中文菜单。常用快捷命令：

| 想做什么 | 输入 |
| --- | --- |
| 打开中文管理菜单 | `tbsx` |
| 查看节点状态、端口和客户端地址 | `tbsx info` |
| 复制分享链接（含密码） | `tbsx link` |
| 导出完整客户端 TOML | `tbsx config --out /root/yamabiko.toml` |
| 修改备注、地址、端口、限速 | `tbsx edit 01` |
| 启动 / 停止 / 重启 | `tbsx start 01` / `tbsx stop 01` / `tbsx restart 01` |
| 重新生成密码 | `tbsx reset 01` |
| 删除节点 | `tbsx del 01` |
| 检查本机依赖、网卡、监听和规则 | `tbsx doctor` |
| 检查 / 修复防火墙规则 | `tbsx firewall check` / `tbsx firewall fix` |
| 备份 / 恢复 | `tbsx backup` / `tbsx restore <备份文件>` |
| 查看 / 自动检测 BBRv3 / 撤销优化 | `tbsx bbr status` / `tbsx bbr auto` / `tbsx bbr restore` |
| 卸载工具 | `tbsx uninstall` |

> 分享链接、二维码和完整配置都包含密码。只在可信终端查看，不要贴到公开群、录屏或日志里。

## 多台 VPS 怎么用

每台 VPS 只管理一个节点，节点各自有独立的公网地址、端口和密码；所有新节点统一使用相同的客户端内网地址 `10.9.0.2/24` 和 FEC 设置。

```text
香港 VPS  ─┐
新加坡 VPS ─┼─→ 同一个 yamabiko（nodes）─→ 运行页点击切换
日本 VPS  ─┘
```

每台新 VPS 都执行同一行安装命令，创建成功后把 `tbsx link` 的链接追加到同一个 yamabiko 配置即可，不需要为每个节点复制一份 TOML。

## 从旧版升级

原版 RC.2、RC.3、RC.4、RC.5 退出旧菜单后，在 VPS 的 root 终端执行：

```sh
wget -O- https://raw.githubusercontent.com/Drsakura/tsubasa-x/83d688ea62b9aa465ae06a205eba2bbb338b3fdf/install.sh | sh -s -- --update-ui
```

没有 wget 时把 `wget -O-` 换成 `curl -fsSL`。确认后只更新管理器，不下载核心、不重启线路。

- 升级后主命令是 **`tbsx`**；旧命令 `tsux` 会保留为兼容别名，建议以后统一用 `tbsx`。
- 已经使用 `10.9.0.2/24` 的统一节点：不需要迁移，直接 `tbsx link`。
- 仍在使用旧 `10.90.N.2/24` 网段：通过不依赖该隧道的 SSH 连接执行 `tbsx migrate`（或菜单 1），确认后迁移到 `10.9.0.0/24`。密码、端口和自启状态保留，运行中的节点会短暂断开；迁移前仍可用菜单 7 导出旧配置。
- 迁移后尚未修改节点时，可用 `tbsx migrate --rollback` 退回旧网段并使用旧客户端配置。

## 非交互安装与参数

```sh
sh install.sh --accept-rc --host hk.example.org --name '香港-自用' --port 15300-15307 --bbr
tbsx
```

- `--install-only`：只安装工具和核心，不创建节点。
- `--archive /path/to/tsubasa-301.01-linux-amd64.tar.gz`：使用预先下载的官方包，仍会校验 SHA-256。
- `--bbr`：仅在确认支持 BBRv3 时启用系统级优化；不替换内核、不重启机器。

## 环境要求与边界

- 目标系统：Debian / Ubuntu（systemd）和 Alpine Linux（OpenRC）；x86_64 或 aarch64。需要 root、systemd 或 OpenRC、可用的 `/dev/net/tun`、Python 3.10+、单一 IPv4 默认出口、iptables 或 iptables-nft。不支持普通 Docker 容器或没有运行 OpenRC 的最小根文件系统。
- 云厂商安全组需要自行放行 UDP 端口；本机监听成功不等于公网一定可达。
- 这是给**可信设备**使用的单节点管理工具，不是多租户隔离或计费面板。每台 VPS 只能管理一个托管节点，即使节点已停止也不能再创建第二个。
- 上游核心固定为 Tsubasa `301.01`，AMD64 / ARM64 校验值内置在脚本中；不查询 `latest`，不自动升级核心。实验性 `-cc` 保持关闭。
- 管理器是 [PolyForm Noncommercial 1.0.0](https://github.com/AFK-in-RL/tsubasa/blob/v301.01/LICENSE) 生态中的非官方工具；仅用于自有或获授权的非商业网络，商业使用请遵守上游许可。
- 当前验证情况：57 项离线回归测试通过；Alpine 3.25.1 虚拟机验证过多节点切换、旧网段迁移和回退；Windows GUI、真实公网 VPS、ARM64 和 systemd 真机仍需按 [CHECKLIST.md](CHECKLIST.md) 验收。

<details>
<summary>技术细节与排查（需要时展开）</summary>

- **固定版本**：核心锁定 [官方 v301.01](https://github.com/AFK-in-RL/tsubasa/releases/tag/v301.01)，Wire Protocol 为 1。脚本内置 AMD64 / ARM64 安装包 SHA-256，不自动追新；`-cc` 有已知问题，保持关闭。
- **服务**：每台 VPS 一个托管节点。systemd 使用 `tsubasa-x@01` 和 journal；Alpine 使用 `tsubasa-x-01` 和 `/var/log/tsubasa-x/01.log`。日志在删除节点后保留，请自行安排轮转。使用 `tbsx log 01` 查看。
- **网段**：新节点统一使用服务端 `10.9.0.1/24`、客户端 `10.9.0.2/24`，避免多台 VPS 在客户端互相冲突。如果 VPS 已有路由占用该网段，脚本会拒绝创建，不会悄悄换地址。
- **防火墙**：为避免上游网关重复管理转发，核心使用 `gateway=false`，由 systemd / OpenRC 钩子维护 IPv4 转发、NAT 和放行。规则带 `tsubasa-x:ID` 标记；停止、删除或启动失败时只清理对应规则，不清空链。启用 firewalld 或独立 nftables 服务时首版会拒绝自动修改；UFW 等工具重载后可用 `tbsx firewall check`，必要时 `tbsx firewall fix`。
- **BBR**：`tbsx bbr auto` 只有在已加载的 `tcp_bbr` 模块报告版本 3 时才设置系统默认 TCP 为 `bbr`、默认队列为 `fq`；`tbsx bbr enable` 表示接受当前 BBR，不保证 v3；`tbsx bbr restore` 恢复原值。此项影响主机新 TCP 连接，不等于调整隧道 UDP 拥塞控制。
- **配置与备份**：管理数据在 `/etc/tsubasa-x/`，限 root 读取；TOML 从线路记录生成，检测到外部修改时拒绝覆盖。备份包含节点密码，请妥善保管。删除或重置后旧密钥仍可能在历史备份中。
- **旧命令兼容**：`/usr/local/bin/tsux` 保留为 `/usr/local/bin/tbsx` 的兼容入口，供已有 systemd / OpenRC 钩子使用；普通用户输入 `tbsx` 即可。卸载时会一并清理。

</details>

## 维护者

修改 `tbsx.py` 或 `build.py` 后执行：

```sh
python3 -B -m unittest -v
python3 -B build.py
sh -n install.sh
```

独立 TOML 解析测试需要 Python 3.11+。发布时更新 README 里的固定提交和 SHA-256，不要使用浮动分支。验收步骤见 [CHECKLIST.md](CHECKLIST.md)。
