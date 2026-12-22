# Tsubasa-X · `tsux`

**0.1.0-rc.4 · 非官方 Linux 测试版** · 每台 VPS 一个节点，多台 VPS 共用一份 yamabiko 网卡配置。支持 Debian / Ubuntu 的 systemd 和 Alpine Linux 的 OpenRC。

## 已装 RC.2 / RC.3？先更新管理器，再迁移旧节点

退出旧菜单后，在同一台 VPS 的 root 终端执行：

```sh
wget -O- https://raw.githubusercontent.com/Drsakura/tsubasa-x/873d4ee47be3/install.sh | sh -s -- --update-ui
```

1. 没有 wget 时把 `wget -O-` 换成 `curl -fsSL`。确认后先备份并更新管理器，不下载核心、不重启线路。仅支持原版 RC.2 / RC.3 且最多一条线路；自改版本和多实例机器保持原样，不删线路。
2. 菜单 **1 迁移网段**（或 `tsux migrate`）。先检查地址冲突，输入 `y` 后备份并将 `10.90.N.0/24` 迁到 `10.9.0.0/24`，同步 TUN、NAT 和转发规则并启用 FEC。密码、端口和自启状态保留；已运行的线路会短暂中断，原先停止的线路保持停止。请选择不依赖该隧道的 SSH 连接操作。
3. 用菜单 7 或 8 更新客户端。启动失败会尝试自动恢复；若迁移后尚未修改节点，可用 `tsux migrate --rollback` 退回旧网段并使用旧客户端配置。未迁移时仍可用 7 导出原配置，但禁止导出易误用的分享链接。

## 一行安装

在测试 VPS 的 **root SSH 终端**里粘贴这一行。Debian、Ubuntu、Alpine 通用，无需预装 Bash 或手动上传文件。Alpine 可直接使用自带的 BusyBox `wget`。

```sh
wget -O- https://raw.githubusercontent.com/Drsakura/tsubasa-x/873d4ee47be3/install.sh | sh
```

如果提示 `wget: not found`，改用下面这行（二选一）：

```sh
curl -fsSL https://raw.githubusercontent.com/Drsakura/tsubasa-x/873d4ee47be3/install.sh | sh
```

1. 确认安装缺失依赖。脚本会自动选 `apt` 或 `apk`，无需手装 Python。
2. 确认服务器地址。如果显示的公网 IP 正确，按回车；如果没有，填服务器公网 IPv4 或域名。不会调用公网 IP 查询服务。
3. 安装和只读 BBRv3 检查的提示写明“回车默认 Y”。修改全机 TCP 参数时默认 N，需明确输入 `y`。线路名和 UDP 端口回车即可自动分配，也可以填 `15300` 或 `15300-15307`。
4. 第一台选 **7**，后续 VPS 选 **8**。云安全组需放行界面显示的 UDP 端口段。以后输入 **`tsux`** 即可管理。重复粘贴无参数安装命令只会打开已安装版本的菜单。

> 这条命令以 root 执行固定提交的[安装脚本](https://github.com/Drsakura/tsubasa-x/blob/873d4ee47be3f707f5c30f6a0d1a6076e601be42/install.sh)，会修改本机网络规则。建议先读脚本、保留控制台入口或快照。也可先下载并比对 SHA-256 `e96935c3570787664e9537aaa40a451b3092fa77b31fdbca22f54ef3b369a8be`，再运行 `sh install.sh`。

## SSH 菜单操作

菜单 1 根据状态显示「添加节点」「迁移网段」或「导入指引」。窄屏输入 `m` 展开或收起。结果保留到按回车，选 `0` 返回原终端。`17` 先查询系统，只在确认支持 BBRv3 后才询问是否修改全机设置。

在 Netcatty 等支持 ANSI 的终端中有首屏展开和耗时操作的等待动画。`TSUX_NO_ANIMATION=1 tsux` 只关闭动效，`NO_COLOR=1 tsux` 关闭颜色，`TSUX_PLAIN=1 tsux` 禁用全部控制序列。`tsux list --json` 不带动画和颜色。

## 系统要求与可选参数

目标系统：Debian 12 / Ubuntu 22.04、24.04 / Alpine Linux（OpenRC）。需要 x86_64 或 aarch64、可用的 `/dev/net/tun`、Python 3.10+、单一 IPv4 默认出口、iptables 或 iptables-nft。Alpine 使用 `apk`、`rc-service`、`rc-update` 和 `supervise-daemon`；不支持普通 Docker 容器或未运行 OpenRC 的最小根文件系统。VPS 若只提供 NAT 映射，请确认内外 UDP 端口一致。未完成公网 VPS 联调，请先在测试机试用。

也可以指定参数，替换下面的示例域名。`--accept-rc` 表示你确认在测试机安装该候选版，不会跳过核心校验或依赖安装确认。

```bash
sh install.sh --accept-rc --host hk.example.org --name '香港-自用' --port 15300-15307 --bbr
tsux
```

- `--install-only` 仅安装工具与核心，不创建线路。`--archive /path/to/tsubasa-301.01-linux-amd64.tar.gz` 使用预先下载的本机架构官方包，仍校验 SHA-256。
- 不接管手工安装的服务，不覆盖已存在的同名命令或目录。重复安装同一版不会增加线路。首条线路创建失败时工具仍保留，可用 `tsux add` 重试。
- **云安全组需要自行放行所选 UDP 端口或整个端口段。** 本机规则和监听检查不能证明外网可达。

## 多台 VPS，如何在同一个 yamabiko 里切换？

```bash
tsux config --out /root/yamabiko.toml  # 第一台，菜单 7 也能查看
tsux link                             # 其他每台 VPS，菜单 8
```

1. **首次**：备份旧配置，在客户端使用第一台导出的完整 TOML，选择网卡模式。它已采用 `nodes`，每条链接独立携带密码，不依赖全局密码。
2. **追加**：在另一台 VPS 选 8，只复制 `tsubasa://` 那一行。核心运行时在 yamabiko「设置 → 表单 → 服务器 → 用链接添加」中粘贴，保存并按提示重启。不要用第二份 TOML 覆盖第一份。多个链接也可手工写入同一行 `nodes` 数组。
3. **切换**：在「运行」页选目标节点。显示名为 `备注 (主机:首端口)`，两台 VPS 备注相同也能区分；必须填写不同的可达端点。同一个节点换密码请更新原条目，勿重复导入。链接、二维码和配置均包含密码，不要公开。

**已有手动配置？** `nodes` 优先于 `exits`，不可只将新链接加入 `nodes` 而把原节点留在 `exits`。先把原节点也转成带独立密码的节点，并核对两边都支持相同的全局设置。脚本不会替你修改 Windows 配置。SOCKS 模式或第三方节点不在此兼容保证内。[上游链接格式](https://github.com/AFK-in-RL/yamabiko/blob/v301.01/internal/subscribe/subscribe.go)不含 `tun-addr` 和 FEC，因此全局需保持 `10.9.0.2/24`、FEC 开、TCP 走流、UDP 走包。客户端本地 LAN、其他 VPN 不应占用该网段。

## 日常管理（以下按 root 书写）

```bash
tsux                             # 菜单；回车刷新
tsux list --json                 # 不含密钥
tsux add --name '香港' --port 20000 --rate 100  # 仅限尚无节点的机器
tsux info                        # 状态、端口、网卡和客户端地址
tsux edit 01                     # 备注、地址、端口、Streams 下行上限
tsux reset 01                    # 重新生成密码，需重新导出配置
tsux start 01                    # stop / restart 同理
tsux disable 01                  # 仅取消开机自启；enable 恢复
tsux log 01                      # Ctrl+C 结束查看
tsux doctor                      # 本机依赖、核心、规则、进程和端口
tsux firewall check              # 核查运行中线路的规则
tsux firewall fix                # 补齐已登记的缺失规则
tsux backup                      # 输出 root 私有备份路径
tsux restore /path/to/backup.json # 只恢复单节点，旧备份确认后统一网段与 FEC
tsux del 01                      # 备份、停止、撤销自启、删除
tsux uninstall                   # 需先删除托管线路，撤销托管的 BBR 设置
```

## 行为与边界

- **服务**：每条线路一个独立服务。systemd 使用 `tsubasa-x@01` 和 journal；Alpine 使用 `tsubasa-x-01` 和 `/var/log/tsubasa-x/01.log`，日志在删除线路后保留，请自行安排轮转。两种平台均使用 `tsux log 01` 查看。OpenRC 重试耗尽时，请检查日志并执行 `tsux stop 01` 清理规则。
- **版本**：锁定 [官方 v301.01](https://github.com/AFK-in-RL/tsubasa/releases/tag/v301.01)，AMD64 / ARM64 包摘要内置在脚本中。只从固定 URL 获取官方压缩包，校验成功后读取指定普通文件。另检查核心报告的版本、Wire 1 与需要的参数。不上网查 `latest`，不自动换版；尚未开放核心升级和跨版本回滚。上游明确 `-cc` 仍有已知问题，默认关闭。
- **网络**：每台 VPS 最多一个托管节点，即使停用也不能再新增。端口段仍属于同一节点（1024–65535，最多 64 个连续 UDP 端口）。统一使用 `10.9.0.1/24` 服务端和 `10.9.0.2/24` 客户端；VPS 上网段冲突时拒绝创建，不会悄悄换成不兼容的地址。仅限可信设备使用，不是多用户隔离方案。
- **规则**：为避免[上游网关](https://github.com/AFK-in-RL/tsubasa/blob/v301.01/netcfg/netcfg.go)与脚本重复管理转发，核心使用 `gateway=false`，由 systemd / OpenRC 服务钩子负责 IPv4 转发、每线路 NAT 和放行。运行时插入带 `tsubasa-x:ID` 标记的 iptables INPUT、FORWARD、POSTROUTING 规则，优先于后续规则；本机 UDP 入口对默认公网网卡所有来源开放，请通过安全组限制来源。停止、删除、启动失败时清理对应规则，不清空链。改端口会短暂停止该实例，若新配置失败尝试恢复原线路。规则由服务自启重建，不调用全局防火墙保存命令。
- **兼容限制**：启用 firewalld、独立 nftables 服务或检测出混合链时会拒绝自动修改。UFW 等工具重载可能移除运行时 iptables 规则，重载后执行 `tsux firewall check`，必要时 `tsux firewall fix`。不要为了本工具关闭防火墙。系统原先未启用 IPv4 转发时按需打开，最后一条线路停止后尝试恢复；检测到其他 MASQUERADE/SNAT 时保留并告警。若有其他路由服务、复杂策略或依赖转发的业务，请使用独立测试 VPS。
- **优化**：`tsux bbr status` 查看；`tsux bbr auto` 仅当已加载的 `tcp_bbr` 模块报告版本 3 且内核提供 `bbr` 时，设置系统默认 TCP 算法为 bbr、默认队列为 fq。`tsux bbr enable` 明确接受当前 BBR，不保证 v3。`tsux bbr restore` 恢复原值。不会替换内核、重启机器或重设已有网卡队列。此项影响主机新 TCP 连接，不等于调整隧道 UDP 拥塞控制。
- **配置**：`/etc/tsubasa-x/` 限 root，线路 JSON 是管理记录，TOML 从记录生成。不要手工改生成文件；检测到差异时拒绝覆盖。备份只包含线路元数据、密码和启停状态，不包含二进制、系统参数或第三方服务。删除或重置后旧密钥仍在历史备份中，妥善保管并自行清理过期备份。卸载保留备份，不卸载系统依赖。
- **发布**：不捆绑上游核心。Tsubasa、yamabiko 适用 [PolyForm Noncommercial 1.0.0](https://github.com/AFK-in-RL/tsubasa/blob/v301.01/LICENSE)。仅用于自有或获授权的非商业网络；公开发布前另行确定管理器许可并完成验收。

## 维护者

修改 `tsux.py` 或 `build.py` 后执行 `python3 -B -m unittest -v && python3 -B build.py && sh -n install.sh`。独立 TOML 解析测试需 Python 3.11+。发布附件为可读单文件 `install.sh` 和源码包；人工核验后更新本页固定提交及摘要，不使用浮动开发分支。见 `CHECKLIST.md`。
