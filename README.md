# Tsubasa-X · `tsux`

**0.1.0-rc.1 · Linux 测试候选版，尚未通过真实 VPS 联调。** 非官方、单机、中文终端管理工具。每条线路使用一组 UDP 端口、一个密码、一个 TUN 网段和独立 systemd 服务。无订阅、无 Web 管理端、无额外常驻管理进程。

## 在测试机安装

推荐干净的 Debian 12 / Ubuntu 22.04、24.04 测试 VPS（以上是目标环境，不是已认证列表）。要求 root、systemd、可用的 `/dev/net/tun`、Python 3.10+、单一 IPv4 默认出口、iptables 或 iptables-nft。云厂商需允许 UDP。先保留控制台入口或快照，勿直接在承载业务的机器上首测。

只需上传 `install.sh`，不需要上传整个源码目录。在脚本所在目录执行：

```bash
sudo bash install.sh
```

按提示填写公网 IPv4 或域名，确认安装候选版；可选择检测 BBRv3。填写线路备注，单端口填 `15300`，端口段填 `15300-15307`，留空则随机找连续 8 个可用端口。缺少依赖时可确认通过 apt 安装。密码自动生成。脚本不会主动查询你的公网 IP。

也可以指定参数，替换下面的示例域名。`--accept-rc` 表示你确认在测试机安装该候选版，不会跳过核心校验或依赖安装确认。

```bash
sudo bash install.sh --accept-rc --host hk.example.org --name '香港-自用' --port 15300-15307 --bbr
sudo tsux
```

- `--install-only` 仅安装工具与核心，不创建线路。`--archive /path/to/tsubasa-301.01-linux-amd64.tar.gz` 使用预先下载的本机架构官方包，仍校验 SHA-256。
- 不接管手工安装的服务，不覆盖已存在的同名命令或目录。重复安装同一版不会增加线路。首条线路创建失败时工具仍保留，可用 `sudo tsux add` 重试。
- **云安全组需要自行放行所选 UDP 端口或整个端口段。** 本机规则和监听检查不能证明外网可达。

## 连接 yamabiko

```bash
sudo tsux list
sudo tsux config 01 --out /root/yamabiko-01.toml
```

将生成的配置用私密方式传到客户端，先备份旧配置，单独加载新配置验证。导出文件不会覆盖已有文件。也可在安全终端执行 `sudo tsux config 01`。ID 以列表为准。`tsux link 01` / `tsux qr 01` 含密码，不要截图公开；后者可选安装 `qrencode`。**首选完整 TOML**：[分享链接格式](https://github.com/AFK-in-RL/yamabiko/blob/v301.01/internal/subscribe/subscribe.go)不能携带地址与 FEC。不同线路使用不同的内网地址，只更换分享链接可能导致 UDP 回程不通。

## 日常管理（以下按 root 书写）

```bash
tsux                             # 菜单；回车刷新
tsux list --json                 # 不含密钥
tsux add --name '备用' --port 20000 --rate 100
tsux info 01                     # 状态、端口、网卡和客户端地址
tsux edit 01                     # 备注、地址、端口、Streams 下行上限、FEC
tsux reset 01                    # 重新生成密码，需重新导出配置
tsux start 01                    # stop / restart 同理
tsux disable 01                  # 仅取消开机自启；enable 恢复
tsux log 01                      # Ctrl+C 结束查看
tsux doctor                      # 本机依赖、核心、规则、进程和端口
tsux firewall check              # 核查运行中线路的规则
tsux firewall fix                # 补齐已登记的缺失规则
tsux backup                      # 输出 root 私有备份路径
tsux restore /path/to/backup.json # 仅恢复缺失线路，冲突则拒绝覆盖
tsux del 01                      # 备份、停止、撤销自启、删除
tsux uninstall                   # 需先删除托管线路，撤销托管的 BBR 设置
```

## 行为与边界

- **版本**：锁定 [官方 v301.01](https://github.com/AFK-in-RL/tsubasa/releases/tag/v301.01)，AMD64 / ARM64 包摘要内置在脚本中。只从固定 URL 获取官方压缩包，校验成功后读取指定普通文件。另检查核心报告的版本、Wire 1 与需要的参数。不上网查 `latest`，不自动换版；尚未开放核心升级和跨版本回滚。上游明确 `-cc` 仍有已知问题，默认关闭。
- **网络**：只管理 IPv4 出口。每条线路从 `10.90.0.0/16` 选择不重叠的 `/24`（服务器 `.1`，客户端 `.2`），范围 1024–65535，每条最多 64 个连续 UDP 端口。线路在同一主机上运行，不提供不可信租户隔离；只给可信设备使用。不能将备注当成身份认证。
- **规则**：为避免[上游网关](https://github.com/AFK-in-RL/tsubasa/blob/v301.01/netcfg/netcfg.go)与脚本重复管理转发，核心使用 `gateway=false`，由 systemd 前后钩子负责 IPv4 转发、每线路 NAT 和放行。运行时插入带 `tsubasa-x:ID` 标记的 iptables INPUT、FORWARD、POSTROUTING 规则，优先于后续规则；本机 UDP 入口对默认公网网卡所有来源开放，请通过安全组限制来源。停止、删除、启动失败时清理对应规则，不清空链。改端口会短暂停止该实例，若新配置失败尝试恢复原线路。规则由服务自启重建，不调用全局防火墙保存命令。
- **兼容限制**：启用 firewalld、独立 nftables 服务或检测出混合链时会拒绝自动修改。UFW 等工具重载可能移除运行时 iptables 规则，重载后执行 `tsux firewall check`，必要时 `tsux firewall fix`。不要为了本工具关闭防火墙。系统原先未启用 IPv4 转发时按需打开，最后一条线路停止后尝试恢复；检测到其他 MASQUERADE/SNAT 时保留并告警。若有其他路由服务、复杂策略或依赖转发的业务，请使用独立测试 VPS。
- **优化**：`tsux bbr status` 查看；`tsux bbr auto` 仅当已加载的 `tcp_bbr` 模块报告版本 3 且内核提供 `bbr` 时，设置系统默认 TCP 算法为 bbr、默认队列为 fq。`tsux bbr enable` 明确接受当前 BBR，不保证 v3。`tsux bbr restore` 恢复原值。不会替换内核、重启机器或重设已有网卡队列。此项影响主机新 TCP 连接，不等于调整隧道 UDP 拥塞控制。
- **配置**：`/etc/tsubasa-x/` 限 root，线路 JSON 是管理记录，TOML 从记录生成。不要手工改生成文件；检测到差异时拒绝覆盖。备份只包含线路元数据、密码和启停状态，不包含二进制、系统参数或第三方服务。删除或重置后旧密钥仍在历史备份中，妥善保管并自行清理过期备份。卸载保留备份，不卸载系统依赖。
- **发布**：不捆绑上游核心。Tsubasa、yamabiko 适用 [PolyForm Noncommercial 1.0.0](https://github.com/AFK-in-RL/tsubasa/blob/v301.01/LICENSE)。仅用于自有或获授权的非商业网络；公开发布前另行确定管理器许可并完成验收。

## 维护者

修改 `tsux.py` 或 `build.py` 后执行 `python3 -B -m unittest -v && python3 -B build.py && bash -n install.sh`。独立 TOML 解析测试需 Python 3.11+。发布附件为可读单文件 `install.sh` 和源码包；固定标签发布前不要向用户提供指向开发分支的安装命令。见 `CHECKLIST.md`。
