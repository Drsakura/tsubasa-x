#!/bin/sh
# Tsubasa-X | generated from build.py and tbsx.py. No remote script loading.
set -eu
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
umask 077
fail() { echo "Tsubasa-X：$*" >&2; exit 1; }
missing_packages() {
    set --
    [ -x /usr/bin/python3 ] || set -- "$@" python3
    if ! command -v ss >/dev/null || ! ip -j -4 route show default >/dev/null 2>&1; then
        set -- "$@" iproute2
    fi
    command -v iptables >/dev/null || set -- "$@" iptables
    if ! command -v sysctl >/dev/null; then
        if [ "$manager" = apk ]; then set -- "$@" procps-ng; else set -- "$@" procps; fi
    fi
    [ -s /etc/ssl/certs/ca-certificates.crt ] || set -- "$@" ca-certificates
    echo "$*"
}
ensure_dependencies() {
    manager=apt
    if [ -f /etc/alpine-release ]; then manager=apk; fi
    # Only fixed package names from missing_packages are split here.
    set -- $(missing_packages)
    [ "$#" -gt 0 ] || return 0
    echo "  正在自动补齐依赖：$*"
    if [ "$manager" = apk ]; then
        apk add --no-cache "$@" </dev/null || fail "无法安装 $*，请检查 Alpine 软件源和网络后重试。"
    else
        command -v apt-get >/dev/null || fail "找不到 apt-get，请用系统包管理器安装：$*"
        apt-get update </dev/null || fail '更新软件包索引失败，请检查软件源和网络后重试。'
        DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends --no-remove -y "$@" </dev/null ||
            fail "无法安装 $*，请检查上方软件包错误后重试。"
    fi
    remaining=$(missing_packages)
    [ -z "$remaining" ] || fail "安装后仍缺少或无法使用：$remaining，请检查上方安装日志和系统权限。"
}
open_existing() {
    (ensure_dependencies) || echo '  自动补装未完成，仍尝试打开原菜单。' >&2
    exec "$1"
}
main() {
if [ "${1:-}" = --help ]; then
    echo 'sh install.sh [--host HOST] [--name NAME] [--port 15300-15303] [--paths 4] [--rate MBPS] [--install-only] [--archive PATH] [--accept-rc]'
    echo 'sh install.sh --update-ui   只更新管理器，不动核心和节点。'
    echo '新装使用 Wire v2，兼容 310 系列。破坏性更新仅涉及 Wire v1 客户端。--accept-rc 表示同意安装测试版。'
    exit 0
fi
[ "$(uname -s)" = Linux ] || fail '请在 Linux VPS 上运行，不是在本地电脑上运行。'
[ "$(id -u)" = 0 ] || fail '请先切换到 root（sudo -i 或 su -），再粘贴安装命令。'
if [ ! -t 0 ] && ( : </dev/tty ) 2>/dev/null; then exec </dev/tty; fi
open_menu=no
if [ "${1:-}" = --update-ui ]; then
    [ "$#" = 1 ] && [ -t 0 ] || fail '菜单更新只能在交互式终端单独执行。'
    if [ ! -f /etc/tsubasa-x/installed.json ] || { [ ! -x /usr/local/bin/tbsx ] && [ ! -x /usr/local/bin/tsux ]; }; then
        fail '未找到旧版管理器。首次安装请去掉 --update-ui。'
    fi
    set -- update-ui
    open_menu=yes
else
if [ "$#" -eq 0 ]; then
    [ -t 0 ] || fail '请在交互式 SSH 终端运行，或保存脚本并指定安装参数。'
    if [ -f /etc/tsubasa-x/installed.json ] && [ -x /usr/local/bin/tbsx ]; then
        echo '已安装，进入现有管理菜单（不会重装或升级）。'
        open_existing /usr/local/bin/tbsx
    elif [ -f /etc/tsubasa-x/installed.json ] && [ -x /usr/local/bin/tsux ]; then
        echo '检测到旧版 tsux，进入现有管理菜单（不会自动升级）。'
        open_existing /usr/local/bin/tsux
    fi
    # The normal one-line entry installs the tools only. All node settings
    # belong to the installed menu, after the installer releases its lock.
    set -- --install-only
    open_menu=yes
fi
case "$(uname -m)" in x86_64|aarch64) ;; *) fail '仅支持 x86_64 或 aarch64。';; esac
if [ -d /run/systemd/system ]; then
    init=systemd
elif [ -f /etc/alpine-release ] && [ -e /run/openrc/softlevel ] && [ -x /sbin/openrc-run ]; then
    init=OpenRC
else
    fail '需要 systemd 或已启动 OpenRC 的 Alpine VPS；普通容器不支持。'
fi
printf '\n  Tsubasa-X    %s / %s    测试版\n\n' "$init" "$(uname -m)"
echo '  新装使用 Wire v2，兼容 310 系列。请确认第三方客户端已适配，Wire v1 无法连接。'
if [ ! -c /dev/net/tun ]; then modprobe tun 2>/dev/null || :; fi
[ -c /dev/net/tun ] || fail '找不到 TUN 虚拟网卡设备，请到 VPS 控制台启用 TUN，或联系服务商。'
ensure_dependencies
set -- install "$@"
fi
/usr/bin/python3 -I -c 'import sys; sys.exit(0 if sys.version_info >= (3,10) else "需要 Python 3.10 或更高版本")'
work=$(mktemp -d /tmp/tsubasa-x.XXXXXXXXXX)
trap 'rm -f -- "$work/tbsx.py"; rmdir -- "$work"' 0
cat > "$work/tbsx.py" <<'TBSX_PY_END'
#!/usr/bin/python3 -I
# Tsubasa-X managed CLI
"""Single-host manager for operator-owned Tsubasa instances. Python >= 3.10."""
import argparse
import ast
import contextlib
import copy
from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
import hashlib
import hmac
import http.client
import io
import ipaddress
import json
import os
from pathlib import Path
import platform
import re
import secrets
import shutil
import socket
import ssl
import statistics
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import unicodedata
from urllib.parse import quote, urlencode, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener, urlopen

VERSION = '0.2.0-beta.4'
RC6_SHA256 = '55925744919c653a5d1c2852486942c365c87c4df212a389b5bdb289bb57ba8e'
RC2_SHA256 = '9f5d26372fdbe92a1e134fc7496658cc66ca494dbbab26c8d2656e407f667f0d'
RC3_SHA256 = '8250b85e3c03b36f9d7e0734d8d2f643808351951c5fa8746bd239bb520321bc'
RC4_SHA256 = '19c1e1174a26a2ef122ffb85444c51f549f9a8c9af07d599a7fc6283316e4746'
RC5_SHA256 = '72992ae1225dd688a18d50cb69206e0a4d44c4d41ad68ba8fe28675b00240b48'
PROFILE = 'tun-v1'
STANDARD_NET = ipaddress.ip_network('10.9.0.0/24')
ONE_ONLY = '每台 VPS 只管理一个节点。修改请选「节点管理」，新增设备请选「设备管理与分享」。'
OLD_CORE = '301.01'
PREVIOUS_CORE = '310.29'
TARGET_CORE = '310.34'
WIRE_V2 = (PREVIOUS_CORE,TARGET_CORE)
WIRE_WARNING = f'破坏性更新：{TARGET_CORE} 仅支持 Wire v2。300/301 客户端无法连接，未适配的第三方客户端也将无法使用。'
CORE_VERSION = TARGET_CORE
HASHES = {
    'amd64': '87b4f806264790dadaeedad9dcbf9487d030bc99ab29b43a58f0e0d73bc1889b',
    'arm64': 'ce67d244425cf653247c830b78444020f6c2f546644ac5fa487f9588080dbb2a',
}
BINARY_HASHES = {
    OLD_CORE: {'amd64':'334953ff7eecc079fa5df82f57155c0329aef50e8c70fa0f731250b6e6d75056',
               'arm64':'449184001796e03c32a7bae5d970b31cbd2ec95e9895d2dbc9f6a695cf38e786'},
    PREVIOUS_CORE: {'amd64':'e189dc486ed482d72dd5acfd5e75a399acdc6dcb429ea86c8bbe5d4e1f86457b',
                    'arm64':'5f6f9bdda32e8e74469674ecf7a78b557c0a067c3553f8c8e5f511ec2278e6d2'},
    TARGET_CORE: {'amd64':'781126bb3a315181297214df511b86d0c014db1fc5b7dbaab2db5944eec1ea0a',
                  'arm64':'7c4a24a41a498390e50f381f1249e7c21ab26af28320e71ea45af4187bdc9dcc'},
}
BASE = Path('/etc/tsubasa-x')
LIB = Path('/usr/local/lib/tsubasa-x')
# `tbsx` is the command users type. Keep a small compatibility wrapper at
# `/usr/local/bin/tsux`: existing systemd/OpenRC hooks already point there.
BIN = Path('/usr/local/bin/tbsx')
LEGACY_BIN = Path('/usr/local/bin/tsux')
UNIT = Path('/etc/systemd/system/tsubasa-x@.service')
CORE = LIB / CORE_VERSION / 'tsubasa-tun'
BBR_CONF = Path('/etc/sysctl.d/99-tsubasa-x-bbr.conf')
FORWARD_LEASE = Path('/run/tsubasa-x.forward')
LOCK_DIR = Path('/run/lock/tsubasa-x')
NFT_CONF = Path('/etc/nftables.conf')
OPENRC = Path('/etc/alpine-release').exists() and not Path('/run/systemd/system').is_dir()
INIT_DIR = Path('/etc/init.d')
RUNLEVEL = Path('/etc/runlevels/default')
LOG_DIR = Path('/var/log/tsubasa-x')
MARK = '# Managed by Tsubasa-X'
SERVICE = MARK + '''
[Unit]
Description=Tsubasa-X UDP instance %i
Wants=network-online.target
After=network-online.target ufw.service netfilter-persistent.service
StartLimitIntervalSec=90
StartLimitBurst=3

[Service]
Type=exec
ExecStartPre=/usr/local/bin/tsux _up %i
ExecStart=/usr/local/lib/tsubasa-x/''' + CORE_VERSION + '''/tsubasa-tun -config /etc/tsubasa-x/%i.toml
ExecStopPost=/usr/local/bin/tsux _down %i
Restart=on-failure
RestartSec=5s
TimeoutStopSec=35s
KillSignal=SIGTERM
LimitNOFILE=1048576
Environment=PATH=/usr/sbin:/usr/bin:/sbin:/bin
UnsetEnvironment=TSUBASA_PASSWORD
UMask=0077
NoNewPrivileges=true
ProtectHome=true
PrivateTmp=true
ProtectControlGroups=true
LockPersonality=true
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_RAW

[Install]
WantedBy=multi-user.target
'''


class Error(Exception):
    pass


def need(condition, message):
    if not condition:
        raise Error(message)


def terminal():
    return (sys.stdout.isatty() and sys.stdin.isatty() and os.getenv('TERM','dumb') not in ('','dumb')
            and not (os.getenv('TBSX_PLAIN') or os.getenv('TSUX_PLAIN')))


def paint(s, code='1;36'):
    if not terminal() or 'NO_COLOR' in os.environ:
        return s
    return f'\033[{code}m{s}\033[0m'


def width():
    return min(100, max(24, shutil.get_terminal_size().columns - 1))


def cell(text, size):
    """Fit unstyled Chinese or ASCII labels to terminal cells, not Python characters."""
    used = 0
    sizes = [2 if unicodedata.east_asian_width(c) in 'FW' else 1 for c in text]
    if sum(sizes) > size:
        for index, n in enumerate(sizes):
            if used+n >= size:
                return text[:index] + '~' + ' '*(size-used-1)
            used += n
    return text + ' '*(size-sum(sizes))


def heading(title):
    print('\n  '+paint(title)+'\n')


@contextlib.contextmanager
def working(label):
    """Only animate real waits. Never run across input(), logs or machine output."""
    if not terminal() or (os.getenv('TBSX_NO_ANIMATION') or os.getenv('TSUX_NO_ANIMATION')):
        yield
        return
    done = threading.Event()
    def animate():
        frame = 0
        while not done.wait(.12):
            glyph = ('|','/','-','\\')[frame % 4]
            print('\r\033[2K  '+paint(glyph)+'  '+cell(label,width()-6).rstrip(),end='',flush=True)
            frame += 1
    worker = threading.Thread(target=animate,daemon=True)
    worker.start()
    try:
        yield
    finally:
        done.set()
        worker.join()
        print('\r\033[2K',end='',flush=True)


@contextlib.contextmanager
def screen():
    # Keep terminal history intact, including the preceding installation result.
    active = terminal()
    if active:
        print('\033[?1049h',end='',flush=True)
    try:
        yield
    finally:
        if active:
            print('\033[0m\033[?1049l',end='',flush=True)


def redraw():
    if terminal():
        print('\033[H\033[2J',end='',flush=True)


def confirm(text, *, default=False):
    hint = 'Y/n · 回车默认 Y' if default else 'y/N · 回车默认 N'
    while True:
        value = input('  '+text+'  '+paint('['+hint+']','36')+' ').strip().lower()
        if not value:
            return default
        if value in ('y','yes','是'):
            return True
        if value in ('n','no','否'):
            return False
        print('  请输入 Y 或 N，或回车使用默认值。')


def run(*args, allowed=(0,), timeout=90):
    p = subprocess.run([str(x) for x in args], capture_output=True, text=True,
                       errors='replace', timeout=timeout, stdin=subprocess.DEVNULL)
    if p.returncode not in allowed:
        raise Error(f'{args[0]} 执行失败 ({p.returncode})：{(p.stderr or p.stdout).strip()[:360]}')
    return p


def output(*args):
    return run(*args).stdout.strip()


def atomic(file, data, mode=0o600):
    if isinstance(data, str):
        data = data.encode()
    fd, tmp = tempfile.mkstemp(dir=file.parent, prefix='.tsux-')
    try:
        with os.fdopen(fd, 'wb') as f:
            f.write(data)
            f.flush()
            if os.name == 'posix':
                os.fchmod(f.fileno(), mode)
            os.fsync(f.fileno())
        os.replace(tmp, file)
    finally:
        Path(tmp).unlink(missing_ok=True)


def write_json(file, obj):
    atomic(file, json.dumps(obj, ensure_ascii=False, indent=2) + '\n')


def read_json(file):
    try:
        return json.loads(file.read_bytes())
    except (UnicodeError, ValueError) as e:
        raise Error(f'{file} 无法解析，未覆盖原文件') from e


@contextlib.contextmanager
def lock(name, wait=False):
    import fcntl
    LOCK_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (LOCK_DIR / (name + '.lock')).open('a') as fd:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX if wait else fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Error('另一个管理操作正在执行，请稍后重试') from None
        yield


def ident(s):
    need(re.fullmatch(r'[0-9]{1,3}', str(s)) and 1 <= int(s) <= 254, 'ID 应为 1–254')
    return f'{int(s):02d}'


def ports(s):
    m = re.fullmatch(r'([0-9]{1,5})(?:-([0-9]{1,5}))?', str(s))
    need(m, '端口应为 15300 或 15300-15307')
    a, b = int(m[1]), int(m[2] or m[1])
    need(1024 <= a <= b <= 65535 and b - a < 64, '允许 1024–65535，连续端口最多 64 个')
    return range(a, b+1)


def port_text(r):
    return str(r.start) if len(r) == 1 else f'{r.start}-{r.stop-1}'


def hostname(s):
    need(isinstance(s, str) and 0 < len(s) <= 253, '请输入公网 IPv4 或域名，不要加端口')
    if re.fullmatch(r'[0-9.]+', s):
        addr = ipaddress.IPv4Address(s)
        need(not (addr.is_unspecified or addr.is_loopback or addr.is_multicast), '不能使用回环、组播或未指定地址')
    else:
        need(all(re.fullmatch(r'[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?', x)
                 for x in s.split('.')), '域名非法，请使用 ASCII 域名')
    return s


def validate(d):
    need(isinstance(d, dict), '线路记录格式不符')
    fields = {'id','name','host','ports','mbps','fec'}
    fields.update({'devices','paths'} if 'devices' in d else {'key'})
    need(set(d)-{'profile'} == fields, '线路记录格式不符')
    if 'profile' in d:
        need(d['profile'] == PROFILE and d['fec'] is True, '统一节点要求 tun-v1 配置并开启 FEC')
    need(ident(d['id']) == d['id'], 'ID 格式错误')
    need(isinstance(d['name'], str) and re.fullmatch(r'[\w .()\-]{1,48}', d['name']) and d['name'].strip(), '备注限 1–48 个中英文、数字、空格、点、括号、短横线和下划线')
    hostname(d['host'])
    need(port_text(ports(d['ports'])) == d['ports'], '端口格式错误')
    need(type(d['mbps']) is int and 0 <= d['mbps'] <= 100000, '限速为 0–100000 Mbps，0 不限速')
    need(type(d['fec']) is bool, 'FEC 数据损坏')
    if 'devices' in d:
        need(type(d['paths']) is int and 1 <= d['paths'] <= 16, '并发路径必须为 1–16')
        items = d['devices']
        need(isinstance(items,list) and 1 <= len(items) <= 64, '请保留 1–64 台设备')
        for x in items:
            need(isinstance(x,dict) and set(x)=={'id','name','ip','enabled','key'}, '设备记录格式不符')
            need(ident(x['id']) == x['id'] and int(x['id']) <= 64 and type(x['enabled']) is bool, '设备编号或状态无效')
            need(x['ip']==str(network(d)[int(x['id'])+1]), '设备地址与分配记录不符')
            need(isinstance(x['name'],str) and re.fullmatch(r'[\w .()\-]{1,32}',x['name']) and x['name'].strip(), '设备备注限 1–32 个中英文、数字、空格、点、括号、短横线和下划线')
        for key in ('id','name','key'):
            need(len({x[key] for x in items})==len(items), '存在重复的设备编号、备注或密钥')
    for x in d.get('devices',[d]):
        need(isinstance(x['key'], str) and re.fullmatch('[0-9a-f]{64}', x['key']), '设备密钥损坏')
    return d


def records():
    result = {}
    for f in sorted(BASE.glob('[0-9]*.json')):
        d = validate(read_json(f))
        need(f.stem == d['id'], '文件名与线路 ID 不一致')
        result[f.stem] = d
    return result


def get(n):
    i = ident(n)
    d = records().get(i)
    need(d, f'没有线路 {i}')
    return d


def network(d):
    # Pre-RC.4 records and firewall journals have no profile. Never reinterpret
    # their addresses on a manager-only update or during old-rule removal.
    if 'profile' not in d:
        return ipaddress.ip_network(f"10.90.{int(ident(d['id']))}.0/24")
    need(d['profile'] == PROFILE, '未知网段配置，拒绝操作')
    return STANDARD_NET


def check_standard_net():
    need(not any(STANDARD_NET.overlaps(net) for net in routes()),
         f'{STANDARD_NET} 与此 VPS 的已有路由重叠。为保证客户端可切换，不自动改用其他网段。')


def node_name(d):
    # Bind the visible name to the endpoint, not to a password or the local ID.
    return f"{d['name']} ({endpoint(d).lower()})"


def service(i):
    if OPENRC:
        return 'tsubasa-x-' + ident(i)
    return f'tsubasa-x@{ident(i)}.service'


def interface(i):
    return 'tsux' + ident(i)


def openrc_script(i):
    i = ident(i)
    return f'''#!/sbin/openrc-run
{MARK}
description="Tsubasa-X UDP instance {i}"
supervisor=supervise-daemon
command="{CORE}"
command_args="-config {BASE}/{i}.toml"
pidfile="/run/tsubasa-x-{i}.pid"
respawn_delay=5
respawn_max=3
respawn_period=90
retry="TERM/20/KILL/5"
umask=0077
output_log="{LOG_DIR}/{i}.log"
error_log="$output_log"
unset TSUBASA_PASSWORD

depend() {{
    # A VPS may already have connectivity via DHCP/cloud-init without ifupdown.
    after net networking firewall iptables
}}

start_pre() {{
    [ -c /dev/net/tun ] || modprobe tun || return 1
    checkpath -d -m 0700 -o root:root "{LOG_DIR}" || return 1
    checkpath -f -m 0600 -o root:root "$output_log" || return 1
    {LEGACY_BIN} _up {i}
}}

start() {{
    default_start && return 0
    {LEGACY_BIN} _down {i}
    return 1
}}

stop_post() {{
    {LEGACY_BIN} _down {i}
}}
'''


def init_path(i):
    return INIT_DIR / service(i)


def check_init(i):
    f = init_path(i)
    need(not f.is_symlink() and f.is_file() and f.read_text() == openrc_script(i),
         f'OpenRC 服务 {f} 缺失或已被修改，拒绝覆盖')


def state_of(i):
    if not OPENRC:
        return run('systemctl','is-active',service(i),allowed=(0,3,4)).stdout.strip()
    check_init(i)
    result = run('rc-service',service(i),'status',allowed=(0,3,4,8,16,32,64))
    return {0:'active',3:'inactive',4:'stopping',8:'starting',16:'inactive',32:'failed',64:'failed'}[result.returncode]


def main_pid(i):
    if not OPENRC:
        return output('systemctl','show','-p','MainPID','--value',service(i))
    # supervise-daemon's PID file identifies the supervisor, not the UDP socket owner.
    for p in Path('/proc').glob('[0-9]*/cmdline'):
        try:
            args = p.read_bytes().split(b'\0')
            if args[:3] == [os.fsencode(CORE),b'-config',os.fsencode(BASE / (i+'.toml'))]:
                return p.parent.name
        except OSError:
            continue
    return ''


def new_device(d, name, key=None):
    used = {x['id'] for x in d.get('devices',[])}
    need(len(used)<64, '设备数已达 64 台上限')
    i = next(n for n in range(1,65) if ident(n) not in used)
    return dict(id=ident(i),name=name.strip(),key=key or secrets.token_hex(32),
                ip=str(network(d)[i+1]),enabled=True)


def as_multi(d, paths=4):
    result = dict(d,paths=paths)
    result['devices'] = [new_device(d,'默认设备',result.pop('key'))]
    return validate(result)


def peer_path(i):
    return BASE / (ident(i)+'.peers.toml')


def socket_path(i):
    return BASE / (ident(i)+'.sock')


def peer_text(d):
    # Stable section names keep counters and sessions on a display-only rename.
    out = [MARK]
    for x in validate(d)['devices']:
        out.extend(['',f'[dev{x["id"]}]',f'password = "{x["key"]}"',f'ips = ["{x["ip"]}"]'])
        if not x['enabled']:
            out.append('refuse = "disabled"')
    return '\n'.join(out)+'\n'


def select_device(d, device=None):
    if 'devices' not in d:
        need(device is None, '当前节点为单设备模式，请先升级核心')
        return {'key':d['key'],'ip':str(network(d)[2]),'enabled':True,'id':'01'}
    items = d['devices']
    if device is None:
        need(len(items)==1, '请先用 tbsx device list 查看编号，再加 --device 编号')
        return items[0]
    match = next((x for x in items if x['id']==ident(device)),None)
    need(match is not None, '设备不存在，请刷新设备列表')
    return match


def server(d):
    validate(d)
    addr = network(d)[1]
    rate = f'max-rate = "{d["mbps"]}M"\n' if d['mbps'] else ''
    if 'devices' in d:
        auth = f'multi = true\npeers = "{peer_path(d["id"]).as_posix()}"\ncontrol = "unix:{socket_path(d["id"]).as_posix()}"'
    else:
        auth = f'password = "{d["key"]}"'
    # Network hooks own NAT and forwarding; never let a second component undo them.
    return f'''{MARK}
mode = "server"
transport = "udp"
listen = "0.0.0.0:{d['ports']}"
tun = "{interface(d['id'])}"
tun-addr = "{addr}/24"
{auth}
gateway = false
streams = true
fec = {str(d['fec']).lower()}
obfs = true
cc = false
{rate}'''


def endpoint(d):
    return f"{d['host']}:{ports(d['ports']).start}"


def client(d, device=None):
    validate(d)
    x = select_device(d,device)
    if d.get('profile') == PROFILE or 'devices' in d:
        credentials = f'nodes = ["{link(d,device)}"]\nactive = "{node_name(d)}"'
    else:
        credentials = f'password = "{d["key"]}"\nexits = ["{d["name"]}={endpoint(d)}"]'
    extra = f'paths = {d["paths"]}\n' if 'devices' in d else ''
    return f'''# yamabiko · {d['name']} · 私密配置，请勿公开
{credentials}
tun-addr = "{x['ip']}/24"
{extra}control = "{'unix:yamabiko.sock' if 'devices' in d else '127.0.0.1:9301'}"
transport = "udp"

[fec]
enabled = {str(d['fec']).lower()}

[obfs]
enabled = true

[streams]
tcp = true
udp = false
'''


def link(d, device=None):
    validate(d)
    need(d.get('profile') == PROFILE or 'devices' in d, '旧网段请先执行 tbsx migrate，或用 tbsx config 导出原配置。')
    x = select_device(d,device)
    need(x['enabled'], '该设备已停用，请先启用')
    params = {'transport':'udp','obfs':'tls'}
    if 'devices' in d:
        # yamabiko 310.34 first start reads ip; Marmot 2.9.28 reads tun.
        # Both must receive the same host prefix, never the network address.
        address = x['ip']+'/24'
        params.update(ip=address,tun=address,paths=d['paths'],fec=str(d['fec']).lower())
    return f"tsubasa://{x['key']}@{endpoint(d)}?{urlencode(params)}#{quote(node_name(d), safe='')}"


def running(i):
    return state_of(i) == 'active'


def enabled(i):
    if OPENRC:
        return (RUNLEVEL / service(i)).is_symlink()
    return run('systemctl','is-enabled','--quiet',service(i),allowed=(0,1,3,4)).returncode == 0


def system(action, i):
    if OPENRC:
        check_init(i)
        if action in ('enable','disable'):
            if enabled(i) != (action=='enable'):
                run('rc-update','add' if action=='enable' else 'del',service(i),'default')
        elif action != 'stop' or state_of(i) != 'inactive':
            run('rc-service',service(i),action)
        return
    run('systemctl',action,service(i))


def occupied():
    rows = output('ss','-H','-lunp').splitlines()
    result = {}
    for row in rows:
        cols = row.split()
        if len(cols) >= 5 and cols[3].rsplit(':',1)[-1].isdigit():
            result.setdefault(int(cols[3].rsplit(':',1)[1]), []).append(row)
    return result


def listening_ports():
    """System-wide listening TCP+UDP ports so node ports avoid x-ui / realm / xray."""
    if not shutil.which('ss'):
        return set()
    rc, out, _ = _probe_cmd('ss', '-H', '-lntu', timeout=5)
    if rc != 0:
        return set()
    found = set()
    for line in out.splitlines():
        parts = line.split()
        if len(parts) < 5:
            continue
        port = parts[4].rsplit(':', 1)[-1]
        if port.isdigit():
            found.add(int(port))
    return found


def check_ports(interval, lines, skip=None):
    for i, other in lines.items():
        if i != skip and set(interval).intersection(ports(other['ports'])):
            raise Error(f"端口与线路 {i}（{other['ports']}）重叠，已停止的线路同样保留端口")


def bind_check(interval):
    interval_set = set(interval)
    if interval_set:
        busy = listening_ports() & interval_set
        need(not busy, '端口已被其他服务监听（TCP/UDP）：' + ', '.join(map(str, sorted(busy))) + '；请更换端口')
    with contextlib.ExitStack() as stack:
        for port in interval:
            sock = stack.enter_context(socket.socket(socket.AF_INET, socket.SOCK_DGRAM))
            try:
                sock.bind(('0.0.0.0', port))
            except OSError as e:
                raise Error(f'UDP {port} 无法绑定：{e}') from e


def auto_ports(lines):
    lo, hi = map(int, Path('/proc/sys/net/ipv4/ip_local_port_range').read_text().split())
    taken = set(occupied()) | listening_ports() | set(range(lo,hi+1))
    for d in lines.values():
        taken.update(ports(d['ports']))
    for s in Path('/proc/sys/net/ipv4/ip_local_reserved_ports').read_text().strip().split(','):
        if s:
            low, _, high = s.partition('-')
            taken.update(range(int(low), int(high or low)+1))
    choices = list(range(15000, 65533, 4))
    secrets.SystemRandom().shuffle(choices)
    for a in choices:
        span = range(a, a+4)
        if taken.isdisjoint(span):
            try:
                bind_check(span)
                return port_text(span)
            except Error:
                continue
    raise Error('未找到连续 4 个可用 UDP 端口，请手动指定')


def routes():
    entries = json.loads(output('ip','-j','-4','route','show','table','all'))
    return [ipaddress.ip_network(x['dst'], strict=False) for x in entries
            if x.get('dst') not in (None,'default','0.0.0.0/0')]


def new_line(name, host, port='', rate=0, paths=4):
    need(not records(), ONE_ONLY)
    check_standard_net()
    spec = port_text(ports(port)) if port else auto_ports({})
    d = validate(dict(id='01', name=name.strip() or 'Tsu-X', host=host, ports=spec,
                      key=secrets.token_hex(32), mbps=rate, fec=True, profile=PROFILE))
    return as_multi(d,paths) if CORE_VERSION in WIRE_V2 else d


def persist(d):
    text = server(d)
    if 'devices' in d:
        atomic(peer_path(d['id']),peer_text(d))
    atomic(BASE / (d['id']+'.toml'), text)
    write_json(BASE / (d['id']+'.json'), d)


def in_sync(d):
    file = BASE / (d['id']+'.toml')
    need(not file.is_symlink() and file.is_file() and file.read_bytes() == server(d).encode(), '服务配置有外部修改，不自动覆盖；请先备份并核对')
    if 'devices' in d:
        f = peer_path(d['id'])
        need(not f.is_symlink() and f.is_file() and f.read_bytes()==peer_text(d).encode(), '设备配置有外部修改，拒绝覆盖')


def healthy(d):
    i = d['id']
    # The core reads each peer before opening the TUN; allow slow VPSes time to start.
    for _ in range(20 + 3*len(d.get('devices',[]))):
        pid = main_pid(i)
        if pid.isdigit() and int(pid) and running(i):
            sockets = occupied()
            if (Path('/sys/class/net') / interface(i)).exists() and all(
                    any(f'pid={pid},' in row for row in sockets.get(p, [])) for p in ports(d['ports'])):
                if 'devices' not in d or live_users(d) is not None:
                    return
        time.sleep(.35)
    hint = f'tail -n 40 {LOG_DIR}/{i}.log' if OPENRC else f'journalctl -u {service(i)} -n 40'
    raise Error(f'网卡或 UDP 监听检查未通过，请查看 {hint}')


def start(d):
    i = d['id']
    in_sync(d)
    if not running(i):
        if not OPENRC:
            run('systemctl','reset-failed',service(i),allowed=(0,1))
        try:
            system('start',i)
            healthy(d)
        except (Exception, KeyboardInterrupt):
            system('stop', i)
            raise
    else:
        healthy(d)


def stop(i):
    system('stop', i)
    if rules_path(i).exists():
        with lock('network',wait=True):
            need(not running(i), '线路重新启动，跳过清理')
            net_down(i)
    need(not (BASE / (i+'.rules')).exists(), f'线路 {i} 有规则尚未清理；请检查防火墙后重试')


def drop_files(i):
    if OPENRC:
        check_init(i)
        init_path(i).unlink()
    if socket_path(i).is_socket() and peer_path(i).is_file():
        socket_path(i).unlink()
    if peer_path(i).is_file() and peer_path(i).read_bytes().startswith((MARK+'\n').encode()):
        peer_path(i).unlink()
    for ext in ('.toml','.json'):
        (BASE / (ident(i)+ext)).unlink(missing_ok=True)


def change(d, old=None, online=True, boot=True):
    validate(d)
    i = d['id']
    lines = records()
    if old is None:
        need(not lines, ONE_ONLY)
        need(d.get('profile') == PROFILE or 'devices' in d, '旧版单节点备份需先转换为统一配置')
        need(not any(network(d).overlaps(net) for net in routes()),'隧道网段与本机路由重叠')
    elif old.get('profile') != d.get('profile'):
        need(len(lines)==1, ONE_ONLY)
        if d.get('profile') == PROFILE:
            check_standard_net()
    need(lines.get(i) == old, '磁盘记录已改变，请重新操作')
    check_ports(ports(d['ports']), lines, i)
    need(not any(x['name'] == d['name'] and k != i for k,x in lines.items()), '备注重复')
    if old:
        in_sync(old)
        need(old.get('devices')==d.get('devices'), '设备变更请使用设备菜单')
        if server(d) == server(old):
            write_json(BASE / (i+'.json'), d)
            return
        online, boot = running(i), enabled(i)
    else:
        need(not any(f.exists() or f.is_symlink() for f in (BASE/(i+'.toml'),rules_path(i),peer_path(i),socket_path(i))), '发现同名资源，请检查残留')
    existing = set(ports(old['ports'])) if old and online else set()
    new_ports = set(ports(d['ports'])) - existing
    if new_ports:
        counted = nft_counted_ports() & set(ports(d['ports']))
        if counted:
            print(paint('  提示：端口 ' + ', '.join(map(str, sorted(counted))) +
                        ' 已被第三方 nftables 计数规则匹配，非阻断但可能与其他面板混算流量。', '33'))
    bind_check(new_ports)
    if old:
        stop(i)
    elif OPENRC:
        f = init_path(i)
        need(not (f.exists() or f.is_symlink() or enabled(i)), '同名 OpenRC 服务已存在，拒绝接管')
        atomic(f, openrc_script(i), 0o755)
    try:
        persist(d)
        if online:
            start(d)
        if not old and boot:
            system('enable',i)
    except (Exception, KeyboardInterrupt) as cause:
        try:
            stop(i)
            if old:
                persist(old)
                if online:
                    start(old)
            else:
                system('disable',i)
                drop_files(i)
        except Exception as failure:
            raise Error(f'变更失败：{cause}；回滚未完成：{failure}。请检查线路 {i}') from failure
        raise Error(f'变更失败，已回滚：{cause}') from cause


def remove(i):
    d = get(i)
    in_sync(d)
    stop(i)
    system('disable',i)
    drop_files(i)
    (BASE/'migration.json').unlink(missing_ok=True)


def extract_core(blob, arch):
    need(hmac.compare_digest(hashlib.sha256(blob).hexdigest(), HASHES[arch]), '安装包 SHA256 不符，拒绝安装')
    member = f'tsubasa-{TARGET_CORE}-linux-{arch}/tsubasa-tun'
    with tarfile.open(fileobj=io.BytesIO(blob), mode='r:gz') as tf:
        m = tf.getmember(member)
        need(m.isfile() and 0 < m.size <= 100*1024**2, '核心包结构不符')
        binary = tf.extractfile(m).read()
        need(binary.startswith(b'\x7fELF') and len(binary) == m.size, '无效 ELF 文件')
        need(int.from_bytes(binary[18:20],'little') == {'amd64':62,'arm64':183}[arch], 'ELF 架构不匹配')
        return binary


def download(arch, local):
    filename = f'tsubasa-{TARGET_CORE}-linux-{arch}.tar.gz'
    url = f'https://github.com/AFK-in-RL/tsubasa/releases/download/v{TARGET_CORE}/{filename}'
    print(f'  固定版本   {filename}')
    with working('读取安装包' if local else '下载官方核心'):
        with (Path(local).open('rb') if local else urlopen(url,timeout=90)) as source:
            blob = source.read(64*1024**2)
    with working('核对 SHA-256 与处理器架构'):
        binary = extract_core(blob, arch)
    print(paint('  ✓ 校验通过','32'))
    return binary


def preflight():
    if OPENRC:
        need(Path('/run/openrc/softlevel').exists() and Path('/sbin/openrc-run').is_file(), '请使用运行 OpenRC 的 Alpine VPS')
        tools = ('rc-service','rc-update','supervise-daemon','tail')
    else:
        need(Path('/run/systemd/system').is_dir(), '需要正在运行的 systemd 或 Alpine OpenRC')
        tools = ('systemctl','journalctl')
    need(Path('/dev/net/tun').is_char_device(), '需要 /dev/net/tun，请先向 VPS 提供商开启 TUN')
    missing = [tool for tool in (*tools,'ip','ss','iptables','sysctl') if not shutil.which(tool)]
    need(not missing, '缺少命令：' + ', '.join(missing) + '；请重新运行安装入口补齐依赖')
    firewall_check()
    wan()


def suggested_host():
    try:
        rows = json.loads(output('ip','-j','-4','addr','show','dev',wan()))
        for dev in rows:
            for addr in dev.get('addr_info',[]):
                ip = ipaddress.IPv4Address(addr['local'])
                if ip.is_global and not ip.is_multicast:
                    return str(ip)
    except (Error,ValueError,OSError,KeyError):
        pass
    return ''


def ask_host():
    candidate = suggested_host()
    hint = f' [回车使用 {candidate}]' if candidate else '（不带端口，NAT 机器请填映射后的公网地址）'
    while True:
        try:
            return hostname(input('  服务器公网 IPv4 或域名'+hint+'：').strip() or candidate)
        except (ValueError,Error):
            print('格式不对，请输入单个 IPv4 或域名，例如 hk.example.org。')


def alias_script():
    """Stable hook path for old units; users should type `tbsx`."""
    return f'#!/bin/sh\n# Tsubasa-X compatibility alias; use tbsx.\nexec "{BIN}" "$@"\n'


def installed_command():
    """Return the managed executable, accepting the RC.5 `tsux` install."""
    if BIN.is_file() and not BIN.is_symlink():
        return BIN
    if LEGACY_BIN.is_file() and not LEGACY_BIN.is_symlink():
        return LEGACY_BIN
    return None


def select_core(version):
    # Service hooks are separate processes. Read the installed version, not the download target.
    global CORE_VERSION, CORE, SERVICE
    need(version in (OLD_CORE,*WIRE_V2), '未知核心版本，拒绝接管')
    SERVICE = SERVICE.replace(f'/{CORE_VERSION}/tsubasa-tun',f'/{version}/tsubasa-tun')
    CORE_VERSION = version
    CORE = LIB / version / 'tsubasa-tun'


def digest(data):
    return hashlib.sha256(data).hexdigest()


# Releases are queried only on demand. The dashboard cache is never an install source.
_MANAGER_RELEASES = 'https://api.github.com/repos/Drsakura/tsubasa-x/releases?per_page=30'
_CORE_RELEASE = 'https://api.github.com/repos/AFK-in-RL/tsubasa/releases/latest'
_ASSET_ROOT = 'https://github.com/Drsakura/tsubasa-x/releases/download/'
_UPDATE_ERRORS = (Error, OSError, http.client.HTTPException, ValueError, RecursionError)


def _version_key(value, core=False):
    if not isinstance(value, str):
        return None
    if core:
        m = re.fullmatch(r'([1-9][0-9]{2,5})\.([0-9]{2,6})', value)
        return tuple(map(int, m.groups())) if m else None
    n = r'(0|[1-9][0-9]{0,6})'
    m = re.fullmatch(n + r'\.' + n + r'\.' + n + r'(?:-(alpha|beta|rc)\.([1-9][0-9]{0,6}))?', value)
    if m:
        major, minor, patch, stage, build = m.groups()
        return (int(major), int(minor), int(patch), ('alpha','beta','rc',None).index(stage), int(build or 0))
    return None


class _ReleaseRedirect(HTTPRedirectHandler):
    # Only the pinned download endpoint may redirect, once, to GitHub's asset CDN.
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        target = urlsplit(newurl)
        need(req.full_url.startswith(_ASSET_ROOT) and target.scheme == 'https'
             and target.netloc in ('release-assets.githubusercontent.com','objects.githubusercontent.com')
             and target.path.startswith('/github-production-release-asset-'), '发布下载重定向不可信，已停止。')
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def _release_fetch(url, limit):
    req = Request(url, headers={'User-Agent':'Tsubasa-X/'+VERSION})
    deadline = time.monotonic() + 15
    with build_opener(_ReleaseRedirect()).open(req, timeout=8) as response:
        need(response.status == 200, 'GitHub 响应异常。')
        data = bytearray()
        while True:
            chunk = response.read1(min(65536, limit + 1 - len(data)))
            need(time.monotonic() <= deadline, 'GitHub 请求超时。')
            if not chunk:
                return bytes(data)
            data.extend(chunk)
            need(len(data) <= limit, 'GitHub 响应过大。')


def _manager_release():
    releases = json.loads(_release_fetch(_MANAGER_RELEASES, 2*1024**2))
    need(isinstance(releases, list), '无法解析脚本发布信息。')
    candidates = []
    for item in releases:
        need(isinstance(item, dict) and isinstance(item.get('tag_name'), str)
             and type(item.get('draft')) is bool, '脚本发布信息不完整。')
        tag = item['tag_name']
        if not item['draft'] and tag.startswith('v') and _version_key(tag[1:]):
            candidates.append(item)
    return max(candidates, key=lambda r: _version_key(r['tag_name'][1:]), default=None)


def _version_line(label, current, latest, core=False):
    key = _version_key(latest, core)
    local = _version_key(current, core)
    if latest == '':
        hint = '暂无匹配发布（当前使用主分支脚本）'
    elif key is None or local is None:
        hint = '未检查或检查失败 · 主菜单选 4 → 1'
    elif key > local:
        hint = f'发现新版 {latest} · 主菜单选 4 → 2'
        if core:
            hint = f'发现新版 {latest}' + (' · 主菜单选 4 → 3' if latest==TARGET_CORE else '（仅提示）')
    elif key == local:
        hint = '与发布版一致'
    else:
        hint = f'已发布 {latest} · 本地较新'
    return f'  {label}  {current}    {hint}'


def version_lines():
    cache = BASE/'updates.json'
    values = {}
    try:
        if cache.is_file() and not cache.is_symlink() and 0 <= time.time()-cache.stat().st_mtime < 86400:
            data = read_json(cache)
            if isinstance(data, dict):
                values = data
    except _UPDATE_ERRORS:
        pass
    wire = '2' if CORE_VERSION in WIRE_V2 else '1'
    lines = [_version_line('脚本', VERSION, values.get('manager')),
             _version_line('核心', CORE_VERSION, values.get('core'), True)+' · Wire v'+wire]
    if not values and not cache.exists():
        lines = [f'脚本  {VERSION} · 选 4 → 1 查新',f'核心  {CORE_VERSION} · Wire v{wire}']
    return lines


def _show_manager_release(release):
    latest = release['tag_name'][1:] if release else ''
    print(_version_line('脚本', VERSION, latest))
    if release:
        print('  最新发布：'+release['tag_name'])
        body = release.get('body')
        if isinstance(body, str) and body.strip():
            # Do not render terminal escapes, bidi controls or unbounded Markdown.
            summary = ''.join(c if c.isprintable() else ' ' for c in body[:800])
            print('  发布说明：'+' '.join(summary.split())[:320])
    return latest


def check_update():
    values = {}
    try:
        with working('查询 Tsubasa-X 发布版本'):
            release = _manager_release()
        values['manager'] = _show_manager_release(release)
    except _UPDATE_ERRORS:
        print('  脚本版本检查失败，请稍后重试（网络、GitHub 限流或发布信息异常）。')
    try:
        with working('查询官方核心版本'):
            core = json.loads(_release_fetch(_CORE_RELEASE, 512*1024))
        tag = core.get('tag_name') if isinstance(core, dict) else None
        need(isinstance(tag, str) and tag.startswith('v') and _version_key(tag[1:], True)
             and core.get('draft') is False, '核心发布信息异常。')
        values['core'] = tag[1:]
        print(_version_line('核心', CORE_VERSION, tag[1:], True))
    except _UPDATE_ERRORS:
        print('  核心版本检查失败，请稍后重试。')
    write_json(BASE/'updates.json', values)


def _manager_source(release):
    tag = release['tag_name']
    url = _ASSET_ROOT + tag + '/tbsx.py'
    assets = release.get('assets')
    matches = [a for a in assets if isinstance(a, dict) and a.get('name') == 'tbsx.py'] if isinstance(assets, list) else []
    need(len(matches) == 1, '发布中缺少唯一的 tbsx.py 附件，暂不支持在线更新。')
    asset = matches[0]
    digest = asset.get('digest')
    need(asset.get('browser_download_url') == url and asset.get('state') == 'uploaded', '脚本附件地址或状态异常。')
    need(isinstance(digest, str) and re.fullmatch(r'sha256:[0-9a-f]{64}', digest), '发布缺少可信的 SHA-256 摘要。')
    size = asset.get('size')
    need(type(size) is int and 0 < size <= 1024**2, '脚本附件大小异常。')
    data = _release_fetch(url, size)
    need(len(data) == size and hmac.compare_digest(hashlib.sha256(data).hexdigest(), digest[7:]), '脚本大小或 SHA-256 校验失败。')
    need(data.startswith(b'#!/usr/bin/python3 -I\n# Tsubasa-X managed CLI\n'), '不是受管理的 Tsubasa-X 脚本。')
    need(manager_version(data)==tag[1:],'脚本版本与发布标签不符。')
    return data


def manager_version(data):
    try:
        tree = ast.parse(data.decode('utf-8'))
    except (SyntaxError, UnicodeError, ValueError, RecursionError) as e:
        raise Error('新版脚本格式错误或与本机 Python 不兼容。') from e
    versions = [node.value for node in tree.body if isinstance(node, ast.Assign)
                and any(isinstance(target, ast.Name) and target.id == 'VERSION' for target in node.targets)]
    need(len(versions)==1 and isinstance(versions[0],ast.Constant) and _version_key(versions[0].value), '管理器缺少有效版本')
    return versions[0].value


def update_manager():
    try:
        with working('复查 Tsubasa-X 最新发布'):
            release = _manager_release()
        latest = _show_manager_release(release)
        if not release:
            return False
        current = _version_key(VERSION)
        need(current, '无法确认本地脚本版本，未更新。')
        if _version_key(latest) <= current:
            return False
        if not confirm(f'下载并校验脚本 {latest}？不更新协议核心。'):
            print('  已取消，未修改。')
            return False
        with working('下载并校验脚本'):
            data = _manager_source(release)
    except (OSError, http.client.HTTPException, ValueError, RecursionError) as e:
        raise Error('无法读取 GitHub 发布或脚本附件，未更新。') from e
    with tempfile.TemporaryDirectory(dir=BASE) as folder:
        source = Path(folder)/'tbsx.py'
        atomic(source, data)
        return update_ui(source=source)


def update_ui(source=None):
    marker = BASE / 'installed.json'
    need(marker.is_file() and not marker.is_symlink() and installed_command() is not None,
         '缺少受管理的安装记录或命令，不执行更新。')
    meta = read_json(marker)
    old_path = installed_command()
    old = old_path.read_bytes()
    new = Path(source or __file__).read_bytes()
    target = VERSION
    if source is not None:
        target = manager_version(new)
        need(_version_key(target) and _version_key(target)>_version_key(VERSION), '拒绝降级管理器')
    need(meta.get('core') == CORE_VERSION and CORE.is_file(), '核心版本不符或核心文件缺失，已停止。')
    alias_ok = (LEGACY_BIN.is_file() and not LEGACY_BIN.is_symlink()
                and LEGACY_BIN.read_bytes() == alias_script().encode())
    if meta.get('version') == target and new == old and old_path == BIN and alias_ok:
        print('  已是当前版本，未修改。')
        return
    expected = {'0.1.0-rc.2':RC2_SHA256,'0.1.0-rc.3':RC3_SHA256,
                '0.1.0-rc.4':RC4_SHA256,'0.1.0-rc.5':RC5_SHA256,'0.1.0-rc.6':RC6_SHA256}.get(meta.get('version'))
    if not expected:
        need(_version_key(meta.get('version')) and _version_key(meta['version'])<_version_key(target), '版本不匹配，拒绝覆盖')
        expected = meta.get('manager_sha256')
    if old_path==BIN:
        need(alias_ok, '服务钩子入口被修改，拒绝覆盖')
    need(expected and hmac.compare_digest(hashlib.sha256(old).hexdigest(), expected),
         '管理器版本不同或文件被修改，未覆盖。')
    lines = records()
    need(len(lines)<=1, '检测到多个旧实例。保留当前版本和所有线路；请先在旧管理器自行整理到单节点。')
    for d in lines.values():
        in_sync(d)
        if OPENRC:
            check_init(d['id'])
    need(meta.get('init') == ('openrc' if OPENRC else 'systemd'), '服务管理方式发生变化，停止更新。')
    heading('Tsubasa-X   /   更新单节点管理器')
    print(f'  {meta["version"]}  →  {target}   ·   核心 {CORE_VERSION} 不变')
    print('  仅更新 tbsx 和版本记录，不改线路、不重启服务。\n')
    need(confirm('备份旧版并更新管理器？',default=True), '已取消，旧版继续可用。')
    with working('备份并校验管理器'):
        folder = BASE/'backups'/(meta['version'].replace('0.1.0-rc.','rc')+'-manager')
        folder.mkdir(mode=0o700,parents=True,exist_ok=True)
        backup_name = 'tbsx' if old_path == BIN else 'tsux'
        atomic(folder/backup_name,old,0o700)
        atomic(folder/'installed.json',marker.read_bytes())
        legacy_before = LEGACY_BIN.read_bytes() if LEGACY_BIN.is_file() and not LEGACY_BIN.is_symlink() else None
        try:
            atomic(BIN,new,0o755)
            atomic(LEGACY_BIN,alias_script(),0o755)
            need(output(BIN,'--version') == f'{target} / core {CORE_VERSION}', '新版自检失败')
            write_json(marker,{**meta,'version':target,'manager_sha256':digest(new),
                               'previous_manager':folder.name,'previous_sha256':digest(old)})
        except (Exception,KeyboardInterrupt):
            if old_path == BIN:
                atomic(BIN,old,0o755)
                if legacy_before is None:
                    LEGACY_BIN.unlink(missing_ok=True)
                else:
                    atomic(LEGACY_BIN,legacy_before,0o755)
            else:
                BIN.unlink(missing_ok=True)
                atomic(LEGACY_BIN,old,0o755)
            atomic(marker,(folder/'installed.json').read_bytes())
            raise
    print(paint('  ✓ 菜单已更新，线路未重启。','32'))
    if lines and next(iter(lines.values())).get('profile') == PROFILE:
        print('  已使用统一网段，不必迁移。分享请选「设备管理与分享」。')
    elif lines:
        print('  原网段不变。')
    if CORE_VERSION==OLD_CORE:
        print('  核心仍是 301.01，原客户端继续使用。准备好 Wire v2 客户端后再选 4 → 3。')
    elif CORE_VERSION==PREVIOUS_CORE:
        print(f'  核心仍是 {CORE_VERSION}，分享链接已适配新版客户端。选 4 → 3 可升级至 {TARGET_CORE}。')
    return True


def rollback_ui():
    marker = BASE/'installed.json'
    meta = read_json(marker)
    name = meta.get('previous_manager','')
    need(re.fullmatch(r'[a-z0-9.\-]+-manager',name), '没有上一版管理器备份')
    folder = BASE/'backups'/name
    prev = read_json(folder/'installed.json')
    need(prev['core']==CORE_VERSION, '请先回滚协议核心，不能让旧脚本管理新核心')
    need((folder/'tbsx').is_file(), '仅支持回滚到使用 tbsx 命令的版本')
    old,new = BIN.read_bytes(),(folder/'tbsx').read_bytes()
    need(not BIN.is_symlink() and digest(old)==meta['manager_sha256'] and digest(new)==meta['previous_sha256'], '管理器或备份有变化')
    if prev['version']=='0.1.0-rc.6':
        need(all('devices' not in d for d in records().values()),'旧管理器不能管理多设备')
    need(confirm(f"回滚管理脚本到 {prev['version']}？不更换核心。"),'已取消')
    try:
        atomic(BIN,new,0o755)
        need(output(BIN,'--version')==f"{prev['version']} / core {CORE_VERSION}",'回滚版本自检失败')
        # A newer core transition may have happened since the manager backup.
        for field in ('core_rollback','previous_v2'):
            prev.pop(field,None)
            if field in meta:
                prev[field] = meta[field]
        write_json(marker,prev)
    except (Exception,KeyboardInterrupt):
        atomic(BIN,old,0o755)
        write_json(marker,meta)
        raise
    print('管理器已回滚，请重新执行 tbsx。')


def verify_core(path, version):
    wire = 2 if version in WIRE_V2 else 1
    need(f'tsubasa-tun {version} (wire protocol {wire};' in output(path,'-version'), '核心版本或 Wire Protocol 不符')
    help_text = run(path,'-h')
    flags = set(re.findall(r'(?m)^\s+-(\S+)', help_text.stdout+'\n'+help_text.stderr))
    required = {'mode','config','listen','tun','tun-addr','streams','gateway','fec','obfs','cc','password','max-rate','transport'}
    if wire==2:
        required.update(('peers','control','multi'))
    need(required <= flags, '核心缺少参数：'+', '.join(sorted(required-flags)))


def apply_core(meta, line):
    same_wire = CORE_VERSION in WIRE_V2 and meta['core'] in WIRE_V2
    select_core(meta['core'])
    if OPENRC:
        if line:
            atomic(init_path(line['id']),openrc_script(line['id']),0o755)
    else:
        atomic(UNIT,SERVICE,0o644)
        run('systemctl','daemon-reload')
    if line and not same_wire:
        persist(line)
        if 'devices' not in line:
            peer_path(line['id']).unlink(missing_ok=True)
            if socket_path(line['id']).is_socket():
                socket_path(line['id']).unlink()
    write_json(BASE/'installed.json',meta)


def record_fingerprint(d):
    return digest(json.dumps(d,sort_keys=True,ensure_ascii=False).encode())


def switch_core(rollback=False, archive=None):
    meta = read_json(BASE/'installed.json')
    lines = records()
    need(len(lines)<=1,ONE_ONLY)
    d = next(iter(lines.values()),None)
    i = d['id'] if d else None
    if not rollback and CORE_VERSION==TARGET_CORE:
        print('已使用本版管理器核验过的核心 '+TARGET_CORE+'。')
        return False
    need(meta['version']==VERSION and meta['core']==CORE_VERSION and meta['init']==('openrc' if OPENRC else 'systemd'), '安装记录不匹配')
    need(CORE.is_file() and not CORE.is_symlink() and not LEGACY_BIN.is_symlink() and LEGACY_BIN.read_bytes()==alias_script().encode(), '服务文件异常')
    arch = {'x86_64':'amd64','aarch64':'arm64'}.get(platform.machine())
    need(arch and arch==meta['arch'],'服务器架构不符')
    need(digest(CORE.read_bytes())==BINARY_HASHES[CORE_VERSION][arch],'运行核心已被修改，拒绝切换')
    if not OPENRC:
        need(not UNIT.is_symlink() and UNIT.read_text()==SERVICE,'systemd 服务已被修改，拒绝覆盖')
    if d:
        in_sync(d)
        if OPENRC:
            check_init(i)
        need(state_of(i) in ('active','inactive'), '请先处理异常服务')
    # Same-wire updates only change the executable. Leave Beta.1's optional
    # Wire v1 rollback fingerprint intact for after a return to 310.29.
    updated = dict(meta)
    if rollback:
        need(CORE_VERSION in WIRE_V2, '没有旧核心回滚点')
        if 'previous_v2' in meta:
            need(CORE_VERSION==TARGET_CORE and meta['previous_v2']==PREVIOUS_CORE, '核心回滚记录无效')
            target = updated.pop('previous_v2')
        else:
            need('core_rollback' in meta, '没有旧核心回滚点')
            target = OLD_CORE
    else:
        target = TARGET_CORE
    updated['core'] = target
    path = LIB/target/'tsubasa-tun'
    need(not path.is_symlink() and not path.parent.is_symlink(), '核心路径异常')
    need(not d or ('devices' in d)==(CORE_VERSION in WIRE_V2),'节点记录与核心模式不符，拒绝切换')
    if target==OLD_CORE:
        saved = updated.pop('core_rollback')
        need(saved==record_fingerprint(d),'迁移后设备或节点已更改，拒绝覆盖。请先备份并人工核对。')
        line = None
        if d:
            line = {k:v for k,v in d.items() if k not in ('devices','paths')}
            line['key'] = select_device(d)['key']
            validate(line)
        need(confirm('回滚至 301.01？Wire v2 客户端将无法连接，需换回旧客户端。'),'已取消')
    elif CORE_VERSION==OLD_CORE:
        need(not d or not any(f.exists() or f.is_symlink() for f in (peer_path(i),socket_path(i))), '发现非托管设备配置或控制接口')
        line = as_multi(d) if d else None
        print(f'  {CORE_VERSION} → {target}（Wire v1 → v2）· 运行中的节点将中断。')
        print(paint('  '+WIRE_WARNING,'1;33'))
        print('  请先确认所有设备都支持 Wire v2。不能确认时请取消，并保留独立 SSH 或 VPS 控制台。')
        print('  原密码和地址迁为默认设备。验证后再添加设备；有后续变更时禁止覆盖回滚。')
        need(confirm('已准备兼容客户端，备份并升级核心？'),'已取消')
        updated['core_rollback'] = record_fingerprint(line)
    else:
        line = d
        print(f'  {CORE_VERSION} → {target} · 均为 Wire v2，保留当前节点和全部设备，不需要重新导入。')
        print('  运行中的节点会短暂中断，本次运行流量统计会清零。')
        need(confirm('备份并回滚协议核心？' if rollback else '备份并升级协议核心？'),'已取消')
        if not rollback:
            updated['previous_v2'] = CORE_VERSION
    if rollback:
        need(path.is_file() and digest(path.read_bytes())==BINARY_HASHES[target][arch],'原核心缺失或有变化')
    else:
        data = download(arch,archive)
        path.parent.mkdir(mode=0o700,exist_ok=True)
        if path.exists():
            need(path.is_file() and path.read_bytes()==data,'已有其他核心文件，不覆盖')
        else:
            atomic(path,data,0o755)
    verify_core(path,target)
    online = bool(d and running(i))
    backup()
    try:
        if d:
            stop(i)
        apply_core(updated,line)
        if online:
            start(line)
    except (Exception,KeyboardInterrupt) as cause:
        try:
            if online and CORE_VERSION==target and read_json(BASE/'installed.json')['core']==target:
                stop(i)
            if CORE_VERSION!=meta['core']:
                apply_core(meta,d)
            if online:
                start(d)
        except Exception as failure:
            raise Error(f'核心切换失败，回滚未完成：{failure}，请从控制台核查。') from cause
        raise Error(f'核心切换失败，已恢复 {meta["core"]}：{cause}') from cause
    print(f'已切换至 {target}，请重新运行 tbsx，并用对应版本客户端实测 TCP 与 UDP。')
    return True


def install(args):
    steps = 2 if args.install_only else 3
    heading(f'01 / 0{steps}    检查服务器')
    with working('检查网卡、服务和防火墙'):
        preflight()
    arch = {'x86_64':'amd64','aarch64':'arm64'}.get(platform.machine())
    need(arch, '仅提供 Linux amd64 和 arm64')
    marker = BASE / 'installed.json'
    if marker.exists():
        need(read_json(marker).get('version') == VERSION and CORE.exists() and BIN.exists() and LEGACY_BIN.exists() and (OPENRC or UNIT.exists()), '已有其他版本或安装不完整，停止覆盖')
        print('当前版本已安装，保留所有线路。运行 tbsx 进入菜单。')
        return
    targets = (BIN,LEGACY_BIN,LIB) if OPENRC else (UNIT,BIN,LEGACY_BIN,LIB)
    need(not any(p.exists() or p.is_symlink() for p in targets), '目标路径已存在，拒绝覆盖。')
    need(not shutil.which('tbsx'), '系统已有同名 tbsx 命令，停止安装')
    need(not shutil.which('tsux'), '系统已有同名 tsux 兼容命令，停止安装')
    if OPENRC:
        need(not any(INIT_DIR.glob('tsubasa-x-*')), '存在同名 OpenRC 服务，停止安装')
    else:
        units = run('systemctl','list-unit-files','--no-legend','--no-pager','tsubasa-x@*.service',allowed=(0,1))
        need(not units.stdout.strip() and not units.stderr.strip(), '存在同名 systemd 服务或无法核实，停止安装')
    need(not records() and not list(BASE.glob('*.toml')), '已有配置，拒绝接管')
    if not args.install_only:
        check_standard_net()
    host = hostname(args.host.strip()) if args.host else ('' if args.install_only else ask_host())
    args.host = host
    print('\n'+paint('  '+WIRE_WARNING,'1;33'))
    print('  每台 VPS 一个节点 · 设备独立地址和密码 · 推荐 yamabiko 310.34 或 Marmot Android 2.9.28。')
    if args.install_only:
        print('  安装后在 tbsx 菜单创建节点。创建前不放行端口、不修改转发规则。')
    else:
        print('  启动线路会放行 UDP、开启 IPv4 转发并添加 NAT。')
    print('  测试版仅用于授权的非商业网络，不提供租户隔离。\n')
    if not args.accept_rc:
        need(confirm('继续安装 Tsubasa-X 测试版？',default=True), '已取消')
    heading(f'02 / 0{steps}    安装服务端')
    binary = download(arch, args.archive)
    source = Path(__file__).read_bytes()
    created = []
    base_created = not BASE.exists()
    try:
        BASE.mkdir(mode=0o700, exist_ok=True)
        need(BASE.is_dir() and not BASE.is_symlink(), '配置目录 /etc/tsubasa-x 异常')
        BIN.parent.mkdir(mode=0o755,exist_ok=True)
        CORE.parent.mkdir(parents=True, mode=0o700)
        files = [(CORE,binary,0o755),(BIN,source,0o755),(LEGACY_BIN,alias_script(),0o755)]
        if not OPENRC:
            files.append((UNIT,SERVICE,0o644))
        for p, data, mode in files:
            atomic(p,data,mode)
            created.append(p)
            if p == CORE:
                verify_core(CORE,TARGET_CORE)
        if not OPENRC:
            run('systemctl','daemon-reload')
        write_json(marker, {'version':VERSION,'core':CORE_VERSION,'manager_sha256':digest(source),'arch':arch,'host':host,'init':'openrc' if OPENRC else 'systemd'})
    except (Exception, KeyboardInterrupt):
        for p in reversed(created):
            p.unlink(missing_ok=True)
        for folder in (CORE.parent,LIB):
            with contextlib.suppress(OSError):
                folder.rmdir()
        if base_created:
            with contextlib.suppress(OSError):
                BASE.rmdir()
        if not OPENRC:
            run('systemctl','daemon-reload')
        raise
    print(paint('  ✓ 安装完成','32')+'   管理命令：tbsx')
    try:
        clock_report = assess_clock(offline=bool(args.archive) or bool(getattr(args,'offline',False)))
        print_clock_report(clock_report, compact=True)
        if (clock_report['level'] in ('warn', 'critical') and interactive_tty()
                and not args.accept_rc and not args.archive):
            if confirm('检测到系统时间偏差风险，是否现在进入时间修复（默认跳过）？', default=False):
                clock_fix(yes=False)
    except Exception:
        print('  时间检查暂不可用，可运行 tbsx clock status 单独检查。')
    if args.bbr:
        try:
            bbr('auto')
        except Exception as e:
            print(f'网络优化未完成：{e}')
    if not args.install_only and (args.name or not args.accept_rc):
        heading('03 / 03    创建本机节点')
        try:
            d = add(args)
        except FAILURES as e:
            raise Error(f'{e}。管理器已安装，输入 tbsx 重新添加，无需重装。') from e
        if not args.accept_rc:
            if interactive_tty():
                # Keep the setup summary in scrollback, not the credentials.
                with screen():
                    print(f"  已启动：{node_name(d)} · 云安全组放行 UDP {d['ports']}")
                    if quick_export(d):
                        input('\n  按回车进入管理菜单 … ')


# Network rules belong to the lifetime of one service. Never flush a chain.
def wan():
    routes4 = json.loads(output('ip','-j','-4','route','show','default'))
    devs = {r.get('dev') for r in routes4}
    need(len(devs) == 1, '需要唯一的默认 IPv4 出口网卡')
    dev = devs.pop()
    need(isinstance(dev,str) and re.fullmatch(r'[\w.:\-]{1,15}', dev) and not dev.startswith('tsux'), '默认出口无效')
    return dev


_NFT_VERDICTS = frozenset(('accept','drop','reject','jump','goto','queue','return',
                           'dnat','snat','masquerade','redirect','tproxy','dup'))
_IPT_MIRROR = frozenset((
    ('filter','INPUT'),('filter','FORWARD'),('filter','OUTPUT'),
    ('nat','PREROUTING'),('nat','POSTROUTING'),('nat','INPUT'),('nat','OUTPUT'),
    ('mangle','PREROUTING'),('mangle','INPUT'),('mangle','FORWARD'),
    ('mangle','OUTPUT'),('mangle','POSTROUTING'),
    ('raw','PREROUTING'),('raw','OUTPUT'),
))


def unit_active(unit):
    if OPENRC:
        return (INIT_DIR / unit).exists() and run('rc-service',unit,'status',allowed=(0,3)).returncode == 0
    return run('systemctl','is-active','--quiet',unit,allowed=(0,3,4)).returncode == 0


def _extract_nft_ports(obj, out):
    if isinstance(obj, dict):
        m = obj.get('match')
        if isinstance(m, dict):
            left = m.get('left')
            if isinstance(left, dict) and isinstance(left.get('payload'), dict) and left['payload'].get('field') in ('dport', 'sport'):
                right = m.get('right')
                if isinstance(right, int):
                    out.add(right)
                elif isinstance(right, dict) and isinstance(right.get('range'), list) and len(right['range']) == 2:
                    a, b = right['range']
                    if isinstance(a, int) and isinstance(b, int) and 0 < a <= b <= 65535 and b - a <= 256:
                        out.update(range(a, b + 1))
        for v in obj.values():
            _extract_nft_ports(v, out)
    elif isinstance(obj, list):
        for item in obj:
            _extract_nft_ports(item, out)


def nft_inventory():
    """Classify kernel nftables ruleset into passive/counting chains vs verdict-altering chains."""
    if not shutil.which('nft'):
        return [], [], set()
    rows = json.loads(output('nft','-j','list','ruleset')).get('nftables', [])
    ruled = {}
    for row in rows:
        r = row.get('rule')
        if isinstance(r, dict):
            ruled.setdefault((r.get('family'), r.get('table'), r.get('chain')), []).append(r)
    counting, verdict, counted_ports = [], [], set()
    for row in rows:
        chain = row.get('chain')
        if not isinstance(chain, dict):
            continue
        fam, table, name = chain.get('family'), chain.get('table'), chain.get('name')
        if fam in ('ip','ip6') and (table, name) in _IPT_MIRROR:
            continue
        acts = set()
        policy = str(chain.get('policy') or 'accept').lower()
        if policy != 'accept':
            acts.add('policy=' + policy)
        chain_rules = ruled.get((fam, table, name), ())
        for rule in chain_rules:
            for expr in rule.get('expr') or ():
                if isinstance(expr, dict):
                    acts |= _NFT_VERDICTS & set(expr)
        info = (fam, table, name, chain.get('hook'), sorted(acts))
        if acts:
            verdict.append(info)
        else:
            counting.append(info)
            for rule in chain_rules:
                _extract_nft_ports(rule.get('expr'), counted_ports)
    return counting, verdict, counted_ports


def nft_counted_ports():
    try:
        _, _, cports = nft_inventory()
        return cports
    except Exception:
        return set()


def nftables_conf_flushes():
    if OPENRC or not NFT_CONF.is_file():
        return False
    try:
        return bool(re.search(r'(?m)^\s*flush\s+ruleset\b', NFT_CONF.read_text(errors='replace')))
    except OSError:
        return False


def iptables_is_nft():
    try:
        return 'nf_tables' in output('iptables','--version')
    except FAILURES:
        return False


def firewall_check(strict=True):
    if unit_active('firewalld'):
        raise Error('firewalld 正在管理规则，首版不覆盖该环境。不要为安装而关闭防火墙。')
    is_nft_backend = iptables_is_nft()
    counting, verdict, _ = nft_inventory()
    relevant_verdict = [x for x in verdict if is_nft_backend and x[0] in ('ip', 'inet') and x[3] in ('prerouting', 'input', 'forward', 'output', 'postrouting', None)]
    if relevant_verdict:
        detail = '、'.join(f'{fam} {t} 链 {n}（{",".join(a)}）' for fam,t,n,h,a in relevant_verdict)
        fam0, tab0 = relevant_verdict[0][0], relevant_verdict[0][1]
        message = (
            f'检测到会改写报文判定的第三方 nftables 规则：{detail}。\n'
            '  本工具只插入带 tsubasa-x:<id> 注释的 iptables 规则，不会修改或清空上述表。\n'
            f'  只读排查命令：nft list table {fam0} {tab0}  |  systemctl cat nftables  |  grep -n "flush" /etc/nftables.conf'
        )
        if strict:
            raise Error(message)
        print(paint('  警告：' + message, '1;33'))
    if counting:
        names = '、'.join(sorted({f'{fam} {t}' for fam,t,n,h,a in counting}))
        print(f'  检测到无判定动作的 nftables 表：{names}（空表或纯计数表，只读共存，不会修改）')
    if is_nft_backend and unit_active('nftables') and nftables_conf_flushes():
        print(paint('  警告：/etc/nftables.conf 含 flush ruleset（当前 iptables 为 nf_tables 后端）；'
                    '执行 systemctl reload/restart/stop nftables 会清空全部表（含本工具规则），'
                    '之后请运行 tbsx firewall fix 或 tbsx restart 01 恢复。','1;33'))
    for table,chain in [('filter','INPUT'),('filter','FORWARD'),('nat','POSTROUTING')]:
        output('iptables','-w','5','-t',table,'-S',chain)


def allowed_hosts(d):
    if 'devices' not in d:
        return [2]
    return sorted(int(x['id'])+1 for x in d['devices'] if x['enabled'])


def rule_specs(d, dev, hosts=None):
    i = d['id']
    iface = interface(i)
    tag = ['-m','comment','--comment','tsubasa-x:'+i]
    result = []
    for n in allowed_hosts(d) if hosts is None else hosts:
        src = str(network(d)[n]) + '/32'
        result.extend([
            ('filter','FORWARD',['-i',iface,'-o',dev,'-s',src,*tag,'-j','ACCEPT']),
            ('filter','FORWARD',['-i',dev,'-o',iface,'-d',src,'-m','conntrack','--ctstate','ESTABLISHED,RELATED',*tag,'-j','ACCEPT']),
            ('nat','POSTROUTING',['-s',src,'-o',dev,*tag,'-j','MASQUERADE']),
        ])
    result.append(('filter','INPUT',['-i',dev,'-p','udp','--dport',d['ports'].replace('-',':'),*tag,'-j','ACCEPT']))
    return result


def ipt(spec, op):
    table, chain, rest = spec
    result = run('iptables','-w','5','-t',table,op,chain,*rest,allowed=(0,1) if op == '-C' else (0,))
    if result.returncode and result.stderr and 'Bad rule' not in result.stderr:
        raise Error('规则查询失败：'+result.stderr[:300])
    return result.returncode == 0


def rules_path(i):
    return BASE / (ident(i)+'.rules')


def load_rules(i):
    state = read_json(rules_path(i))
    dev = state['dev']
    need(isinstance(dev,str) and re.fullmatch(r'[\w.:\-]{1,15}',dev), '无法识别原网卡')
    spec = dict(id=i,ports=port_text(ports(state['ports'])))
    if 'profile' in state:
        spec['profile'] = state['profile']
    hosts = state.get('hosts',[2])
    need(isinstance(hosts,list) and len(hosts)<=64 and all(type(n) is int and 2<=n<=65 for n in hosts)
         and sorted(set(hosts))==hosts, '规则中的设备地址无效')
    return rule_specs(spec,dev,hosts)


def net_down(i):
    if not rules_path(i).exists():
        return
    for spec in reversed(load_rules(i)):
        if ipt(spec,'-C'):
            ipt(spec,'-D')
            need(not ipt(spec,'-C'), '检测到重复规则，请核实防火墙状态')
    rules_path(i).unlink()
    restore_forwarding()


def restore_forwarding():
    # A volatile lease belongs to this boot only. Never turn off existing forwarding.
    state = FORWARD_LEASE
    if not state.exists() or any(BASE.glob('*.rules')):
        return
    need(state.read_text() == MARK, 'IPv4 转发记录有外部变更')
    nat = output('iptables','-w','5','-t','nat','-S')
    if any(s in nat for s in ('MASQUERADE','-j SNAT')):
        print('检测到其他 NAT，保留 IPv4 转发，请管理员核实。',file=sys.stderr)
    else:
        run('sysctl','-w','net.ipv4.ip_forward=0')
    state.unlink()


def net_up(d):
    i = d['id']
    in_sync(d)
    check_ports(ports(d['ports']), records(), i)
    firewall_check(strict=False)
    dev = wan()
    need(not (Path('/sys/class/net') / interface(i)).exists(), '网卡名称冲突')
    need(not any(network(d).overlaps(net) for net in routes()), '隧道网段与本机路由冲突')
    bind_check(ports(d['ports']))
    net_down(i)
    specs = rule_specs(d,dev)
    need(not any(ipt(spec,'-C') for spec in specs), '检测到未登记的同名防火墙规则，拒绝接管')
    state = {'dev':dev,'ports':d['ports'],'hosts':allowed_hosts(d)}
    if 'profile' in d:
        state['profile'] = d['profile']
    write_json(rules_path(i), state)
    try:
        if output('sysctl','-n','net.ipv4.ip_forward') != '1':
            atomic(FORWARD_LEASE, MARK)
            run('sysctl','-w','net.ipv4.ip_forward=1')
        for spec in specs:
            ipt(spec,'-I')
            need(ipt(spec,'-C'), '规则写入后回读失败')
    except Exception:
        net_down(i)
        raise


def firewall(action):
    firewall_check(strict=(action == 'fix'))
    missing = []
    for i in records():
        if not running(i):
            print(i, '存在残留规则，请执行 tbsx stop '+i if rules_path(i).exists() else '未运行')
            continue
        need(rules_path(i).exists(), f'{i} 无防火墙记录，请重启线路')
        specs = load_rules(i)
        need(specs == rule_specs(get(i),wan()), '设备、出口或端口已变化，请重启线路')
        if action == 'fix':
            for spec in specs:
                if not ipt(spec,'-C'):
                    ipt(spec,'-I')
        ok = all(ipt(s,'-C') for s in specs)
        print(i, '本机规则存在' if ok else f'缺少规则（可执行 tbsx firewall fix 或 tbsx restart {i} 恢复）', '· 云安全组未验证')
        if not ok:
            missing.append(i)
    need(not missing, '请检查线路规则：'+', '.join(missing))


def control(d, reload=False):
    # The core listens in the root-only configuration directory, never on a public port.
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        sock.settimeout(90 if reload else 1)
        sock.connect(str(socket_path(d['id'])))
        path = 'POST /v1/reload' if reload else 'GET /v1/users'
        sock.sendall((path+' HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nContent-Length: 0\r\n\r\n').encode())
        try:
            with http.client.HTTPResponse(sock) as response:
                response.begin()
                need(response.status==200, f'核心拒绝请求（HTTP {response.status}），请检查本地服务日志')
                body = json.loads(response.read(65536))
        except (http.client.HTTPException,ValueError) as e:
            raise Error('核心控制接口响应无效') from e
    if reload:
        need(isinstance(body,dict) and all(isinstance(body.get(k),list) for k in ('added','changed','removed')), '热更新结果无效')
    return body


def live_users(d):
    try:
        rows = control(d)
        if not isinstance(rows,list) or len(rows)!=len(d['devices']):
            return None
        by_name = {r['name']:r for r in rows}
        if set(by_name)!={'dev'+x['id'] for x in d['devices']}:
            return None
        for r in rows:
            if not all(type(r[k]) is int and r[k]>=0 for k in ('sessions','bytes_from_client','bytes_to_client')):
                return None
        return by_name
    except (Error,OSError,KeyError,TypeError,AttributeError):
        return None


def display_bytes(n):
    for unit in ('B','KiB','MiB','GiB','TiB','PiB'):
        if n<1024 or unit=='PiB':
            return f'{n:.1f}{unit}' if unit!='B' else f'{n}B'
        n /= 1024


def usage_summary(d):
    stats = live_users(d)
    if stats is None:
        return f"设备 {len(d['devices'])}/64 · 暂无实时统计"
    online = sum(r['sessions']>0 for r in stats.values())
    up,down = (display_bytes(sum(r[k] for r in stats.values())) for k in ('bytes_from_client','bytes_to_client'))
    return f'在线 {online}/{len(stats)} · 本次运行 ↑ {up} ↓ {down}'


def device_lines(d):
    stats = live_users(d)
    w = width()
    lines = ['  ID  状态  备注' if not stats else '  设备 · 本次运行流量']
    for x in d['devices']:
        r = (stats or {}).get('dev'+x['id'])
        status = '停用' if not x['enabled'] else '未知' if r is None else '在线' if r['sessions'] else '离线'
        text = f"  {x['id']}  {status}  " + cell(x['name'], min(24,w-12))
        if r:
            traffic = f"↑ {display_bytes(r['bytes_from_client'])}  ↓ {display_bytes(r['bytes_to_client'])}"
            text += ('\n  ' if w<64 else '  ')+traffic
        lines.extend(text.rstrip().splitlines())
    return lines


def save_devices(old, new):
    validate(new)
    i = old['id']
    need(get(i)==old, '设备列表有变化，请刷新后重试')
    in_sync(old)
    record = BASE/(i+'.json')
    if peer_text(old)==peer_text(new):
        write_json(record,new)
        return
    state = state_of(i)
    need(state in ('active','inactive','failed'), '服务正在切换，请稍后重试')
    online = state=='active'
    changed, reloading = [],False
    journal = rules_path(i)
    with lock('network',wait=True):
        need(state_of(i)==state and journal.exists()==online, '服务或网络记录有变化，请先检查节点')
        if online:
            saved = read_json(journal)
            dev = wan()
            before,after = rule_specs(old,dev),rule_specs(new,dev)
            need(load_rules(i)==before and live_users(old) is not None, '设备、网络规则或控制接口异常，请先诊断')
            add = [r for r in after if r not in before]
            remove = [r for r in before if r not in after]
            need(not any(ipt(r,'-C') for r in add) and all(ipt(r,'-C') for r in remove), '当前防火墙与设备记录不符')
        try:
            if online and add:
                # Journal additions before the first insert, so stop can clean up on interruption.
                write_json(journal,{**saved,'hosts':sorted(set(allowed_hosts(old)+allowed_hosts(new)))})
                for r in add:
                    changed.append((r,False))
                    ipt(r,'-I')
                    need(ipt(r,'-C'),'新增设备规则校验失败')
            atomic(peer_path(i),peer_text(new))
            if online:
                reloading = True
                control(new,reload=True)
                need(live_users(new) is not None, '设备热更新后校验失败')
                for r in remove:
                    changed.append((r,True))
                    ipt(r,'-D')
                    need(not ipt(r,'-C'),'设备规则移除失败')
                if remove:
                    write_json(journal,{**saved,'hosts':allowed_hosts(new)})
            write_json(record,new)
        except (Exception,KeyboardInterrupt) as cause:
            try:
                atomic(peer_path(i),peer_text(old))
                write_json(record,old)
                if online:
                    for r,wanted in reversed(changed):
                        if ipt(r,'-C')!=wanted:
                            ipt(r,'-I' if wanted else '-D')
                        need(ipt(r,'-C')==wanted,'网络规则还原失败')
                    write_json(journal,saved)
                    if reloading:
                        control(old,reload=True)
                        need(live_users(old) is not None,'原设备列表未生效')
            except Exception as failure:
                raise Error(f'设备变更失败，回滚未确认：{failure}。请检查日志并重启节点。') from cause
            raise Error(f'设备变更失败，已恢复原配置：{cause}') from cause


def device_action(a):
    lines = records()
    need(len(lines)==1, '请先创建节点')
    old = next(iter(lines.values()))
    need('devices' in old, '该节点仍为单设备模式；请先准备兼容客户端并升级协议核心')
    if a.action=='list':
        print('\n'.join(device_lines(old)))
        return
    d = copy.deepcopy(old)
    items = d['devices']
    if a.action=='add':
        x = new_device(d, a.name or input('  新设备备注：'))
        items.append(x)
    else:
        x = select_device(d,a.device)
        if a.action=='rename':
            x['name'] = (a.name or input('  新设备备注：')).strip()
        elif a.action=='del':
            need(len(items)>1, '至少保留一台设备，可选择停用')
            need(confirm(f"删除设备「{x['name']}」并断开其连接？"),'已取消')
            items.remove(x)
        elif a.action=='reset':
            need(confirm(f"重置「{x['name']}」密码？旧配置将失效。"),'已取消')
            x['key'] = secrets.token_hex(32)
        else:
            if a.action=='disable':
                need(confirm(f"停用设备「{x['name']}」并断开其连接？"),'已取消')
            x['enabled'] = a.action=='enable'
    validate(d)
    if d==old:
        print('无需更改。')
        return
    if a.action in ('del','reset'):
        backup()
    with working('更新设备'):
        save_devices(old,d)
    print(f"  已更新设备 {x['id']}  {x['name']}，未重启节点。")
    if a.action in ('add','reset') and x['enabled']:
        print(f"  设备地址 {x['ip']}/24 · 可在「设备管理与分享」获取专属配置。")
        if getattr(a,'interactive',False):
            quick_export(d,x['id'])


TCP = 'net.ipv4.tcp_congestion_control'
QUEUE = 'net.core.default_qdisc'


# Clock diagnostics: read-only evidence collection, assessment, and formatting.
CLOCK_HTTPS_URLS = (
    'https://www.cloudflare.com/',
    'https://www.google.com/generate_204',
    'https://www.apple.com/library/test/success.html',
)
CLOCK_WARN_SEC = 90.0
CLOCK_MAX_SEC = 120.0
CLOCK_VERIFIED_CORES = frozenset((OLD_CORE, PREVIOUS_CORE, TARGET_CORE))


def _clock_now():
    return time.time(), time.monotonic()


def _clock_tz_name():
    try:
        tz = datetime.now().astimezone().tzname() or ''
        off = datetime.now().astimezone().strftime('%z')
        if off and len(off) == 5:
            off = off[:3] + ':' + off[3:]
        return f'{tz} (UTC{off})'.strip() if tz else f'UTC{off}'
    except Exception:
        return '未知'


def _probe_cmd(*args, timeout=5):
    try:
        p = subprocess.run([str(x) for x in args], capture_output=True, text=True,
                           errors='replace', timeout=timeout, stdin=subprocess.DEVNULL)
        return p.returncode, p.stdout, p.stderr
    except (OSError, subprocess.SubprocessError):
        return -1, '', ''


def _service_state(name):
    if OPENRC:
        unit = INIT_DIR / name
        if not unit.exists():
            return False, False
        rc, out, _ = _probe_cmd('rc-service', name, 'status', timeout=5)
        return True, rc == 0 or 'started' in out.lower()
    if not shutil.which('systemctl'):
        return False, False
    rc, out, _ = _probe_cmd('systemctl', 'show', '-p', 'LoadState', '-p', 'ActiveState', '--value', name, timeout=5)
    if rc != 0:
        return False, False
    lines = [x.strip() for x in out.splitlines()]
    load = lines[0] if lines else ''
    active = lines[1] if len(lines) > 1 else ''
    installed = load not in ('', 'not-found')
    return installed, active == 'active'


def _parse_chrony_tracking(text):
    info = {}
    for line in text.splitlines():
        if ':' not in line:
            continue
        k, v = line.split(':', 1)
        info[k.strip()] = v.strip()
    ref = info.get('Reference ID', '')
    stratum_raw = info.get('Stratum', '')
    leap = info.get('Leap status', '')
    sys_time = info.get('System time', '')
    ref_time = info.get('Ref time (UTC)', '')
    if not sys_time:
        return None
    m = re.search(r'([0-9]+(?:\.[0-9]+)?)\s+seconds\s+(fast|slow)\s+of\s+NTP\s+time', sys_time)
    if not m:
        return None
    mag = float(m.group(1))
    offset = mag if m.group(2) == 'fast' else -mag
    try:
        stratum = int(stratum_raw.split()[0])
    except (ValueError, IndexError):
        stratum = 0
    # Reject unsynced, stratum 0/16, local ref, or stale/invalid leap.
    local_ref = ref.startswith('7F7F0101') or '(LOCAL' in ref.upper() or ref.startswith('00000000')
    leap_ok = leap.lower() in ('normal', 'insert second', 'delete second')
    stale = False
    if ref_time:
        try:
            # Format: Thu Dec 24 15:40:00 2026
            dt = datetime.strptime(ref_time, '%a %b %d %H:%M:%S %Y').replace(tzinfo=timezone.utc)
            wall, _ = _clock_now()
            if abs(wall - dt.timestamp()) > 86400 * 7:
                stale = True
        except ValueError:
            pass
    usable = (not local_ref) and leap_ok and (1 <= stratum <= 15) and (not stale)
    return {
        'offset': offset,
        'usable': usable,
        'ref': ref,
        'stratum': stratum,
        'leap': leap,
        'stale': stale,
        'local_ref': local_ref,
    }


def _parse_chrony_sources(text):
    selected = []
    total = 0
    for line in text.splitlines():
        s = line.strip()
        if not s or s.startswith(('MS ', '==')):
            continue
        if len(s) >= 2 and s[0] in '^=#':
            total += 1
            if s[1] == '*':
                parts = s.split()
                name = parts[1] if len(parts) > 1 else s[2:]
                selected.append((s[0], name))
    external_selected = [name for kind, name in selected if kind != '#' and not name.startswith('127.')]
    return {'total': total, 'selected': external_selected}


def _parse_timedatectl(text):
    kv = {}
    for line in text.splitlines():
        if '=' in line:
            k, v = line.split('=', 1)
            kv[k.strip()] = v.strip()
    synced = kv.get('NTPSynchronized', '').lower() == 'yes'
    ntp = kv.get('NTP', '').lower() == 'yes'
    return {'synced': synced, 'ntp': ntp, 'raw': kv}


def _parse_timesync_status(text):
    m = re.search(r'Offset:\s*([+-]?[0-9]+(?:\.[0-9]+)?)\s*(us|ms|s|min|h)\b', text)
    if not m:
        return None
    val = float(m.group(1))
    unit = m.group(2)
    scale = {'us': 1e-6, 'ms': 1e-3, 's': 1.0, 'min': 60.0, 'h': 3600.0}[unit]
    # timesyncd Offset is (remote - local) in systemd; negate so positive = local fast.
    return -(val * scale)


def _parse_ntpq_peers(text):
    for line in text.splitlines():
        if line.startswith('*'):
            parts = line.split()
            if len(parts) >= 9:
                remote = parts[0][1:]
                if remote.startswith(('127.', 'LOCAL')):
                    continue
                try:
                    # ntpq offset is in milliseconds, (remote - local); negate so positive = local fast.
                    off_ms = float(parts[8])
                    return {'remote': remote, 'offset': -(off_ms / 1000.0)}
                except ValueError:
                    continue
    return None


def collect_local_clock():
    candidates = ('chronyd', 'chrony', 'systemd-timesyncd', 'ntpd', 'ntp', 'openntpd', 'ntpsec')
    installed = []
    running_svcs = []
    seen_family = set()
    for name in candidates:
        fam = 'chrony' if name.startswith('chrony') else 'ntpd' if name in ('ntpd', 'ntp', 'ntpsec') else name
        if fam in seen_family:
            continue
        inst, act = _service_state(name)
        if inst or act:
            seen_family.add(fam)
            installed.append(name)
            if act:
                running_svcs.append(name)

    local_offset = None
    local_uncertainty = 0.0
    local_source = ''
    local_synced = False
    notes = []

    # 1. chronyc (preferred)
    if shutil.which('chronyc'):
        rc_t, out_t, _ = _probe_cmd('chronyc', '-n', 'tracking', timeout=3)
        rc_s, out_s, _ = _probe_cmd('chronyc', '-n', 'sources', timeout=3)
        if rc_t == 0:
            tr = _parse_chrony_tracking(out_t)
            src = _parse_chrony_sources(out_s) if rc_s == 0 else {'total': 0, 'selected': []}
            if tr and tr['usable'] and src['selected']:
                local_offset = tr['offset']
                local_uncertainty = 0.5
                local_source = f"chrony（外部源 {src['selected'][0]}）"
                local_synced = True
            elif tr:
                if not src['selected']:
                    notes.append('chrony 已运行但尚未选中有效外部时间源')
                elif tr['local_ref']:
                    notes.append('chrony 当前仅使用本地参考源')
                elif tr['stale']:
                    notes.append('chrony 最近同步时间明显过期')
                else:
                    notes.append(f"chrony 跟踪状态不可用（Leap: {tr['leap'] or '未知'}）")

    # 2. systemd-timesyncd / timedatectl
    if local_offset is None and shutil.which('timedatectl'):
        rc, out, _ = _probe_cmd('timedatectl', 'show', timeout=3)
        if rc == 0:
            td = _parse_timedatectl(out)
            if td['synced']:
                local_synced = True
                rc2, out2, _ = _probe_cmd('timedatectl', 'timesync-status', timeout=3)
                off = _parse_timesync_status(out2) if rc2 == 0 else None
                if off is not None:
                    local_offset = off
                    local_uncertainty = 1.0
                    local_source = 'systemd-timesyncd'
                else:
                    notes.append('timedatectl 显示已同步，但缺少可验证的具体偏差数值')
            elif td['ntp']:
                notes.append('systemd 时间同步已启用但尚未完成同步')

    # 3. ntpq (ntpd / ntpsec)
    if local_offset is None and shutil.which('ntpq'):
        rc, out, _ = _probe_cmd('ntpq', '-pn', timeout=3)
        if rc == 0:
            peer = _parse_ntpq_peers(out)
            if peer:
                local_offset = peer['offset']
                local_uncertainty = 0.5
                local_source = f"ntpd（外部源 {peer['remote']}）"
                local_synced = True
            elif any(s in ('ntpd', 'ntp', 'ntpsec') for s in running_svcs):
                notes.append('ntpd 已运行但尚未选中有效外部时间源')

    return {
        'installed': installed,
        'running': running_svcs,
        'synced': local_synced,
        'offset': local_offset,
        'uncertainty': local_uncertainty,
        'source': local_source,
        'notes': notes,
    }


def _https_head_sample(url, timeout=2.0):
    u = urlsplit(url)
    host = u.hostname
    port = u.port or 443
    path = u.path or '/'
    if u.query:
        path += '?' + u.query
    ctx = ssl.create_default_context()
    w0, m0 = _clock_now()
    conn = http.client.HTTPSConnection(host, port, timeout=timeout, context=ctx)
    try:
        conn.request('HEAD', path, headers={
            'Host': host,
            'User-Agent': 'Tsubasa-X/' + VERSION,
            'Cache-Control': 'no-cache, no-store, max-age=0',
            'Pragma': 'no-cache',
            'Connection': 'close',
        })
        resp = conn.getresponse()
        resp.read(0)
        w1, m1 = _clock_now()
        status = resp.status
        headers = {k.lower(): v for k, v in resp.getheaders()}
    finally:
        with contextlib.suppress(Exception):
            conn.close()

    rtt = m1 - m0
    if rtt < 0 or rtt > 3.5:
        return {'url': url, 'ok': False, 'reason': 'rtt'}
    # Detect wall-clock jump during sampling.
    if abs((w1 - w0) - rtt) > 1.5:
        return {'url': url, 'ok': False, 'reason': 'jump'}
    # Reject redirects, error pages, or obvious cached responses.
    if status >= 400 or 300 <= status < 400:
        return {'url': url, 'ok': False, 'reason': f'http-{status}'}
    age_raw = headers.get('age', '').strip()
    if age_raw:
        try:
            if float(age_raw) > 2.0:
                return {'url': url, 'ok': False, 'reason': 'cached'}
        except ValueError:
            pass
    date_hdr = headers.get('date', '').strip()
    if not date_hdr:
        return {'url': url, 'ok': False, 'reason': 'no-date'}
    try:
        dt = parsedate_to_datetime(date_hdr)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        remote_ts = dt.timestamp()
    except (TypeError, ValueError, OverflowError):
        return {'url': url, 'ok': False, 'reason': 'bad-date'}
    mid = (w0 + w1) / 2.0
    return {
        'url': url,
        'ok': True,
        'offset': mid - remote_ts,
        'rtt': rtt,
    }


def probe_https_clock(urls=CLOCK_HTTPS_URLS, per_timeout=2.0, total_timeout=3.8):
    results = [None] * len(urls)
    done_events = [threading.Event() for _ in urls]

    def worker(idx, url):
        try:
            results[idx] = _https_head_sample(url, timeout=per_timeout)
        except ssl.SSLError:
            results[idx] = {'url': url, 'ok': False, 'reason': 'tls'}
        except (OSError, http.client.HTTPException, ValueError):
            results[idx] = {'url': url, 'ok': False, 'reason': 'net'}
        finally:
            done_events[idx].set()

    deadline = time.monotonic() + total_timeout
    for idx, url in enumerate(urls):
        t = threading.Thread(target=worker, args=(idx, url), daemon=True)
        t.start()
    # Wait up to total_timeout without blocking indefinitely on stuck DNS resolvers.
    for ev in done_events:
        rem = deadline - time.monotonic()
        if rem <= 0:
            break
        ev.wait(rem)

    samples = []
    errors = []
    for idx, url in enumerate(urls):
        res = results[idx]
        if res is None:
            errors.append((url, 'timeout'))
        elif res.get('ok'):
            samples.append(res)
        else:
            errors.append((url, res.get('reason', 'err')))
    return samples, errors


def _cluster_https_samples(samples, agree_sec=3.0):
    if not samples:
        return None, 0.0, 0, 'unreachable'
    if len(samples) == 1:
        s = samples[0]
        unc = 1.0 + s['rtt'] / 2.0
        return s['offset'], unc, 1, 'single'
    # Find largest subset where max - min <= agree_sec.
    ordered = sorted(samples, key=lambda x: x['offset'])
    best = []
    for i in range(len(ordered)):
        group = [x for x in ordered[i:] if x['offset'] - ordered[i]['offset'] <= agree_sec]
        if len(group) > len(best):
            best = group
    if len(best) < 2:
        return None, 0.0, len(samples), 'conflict'
    offs = [x['offset'] for x in best]
    med = statistics.median(offs)
    spread = (max(offs) - min(offs)) / 2.0
    max_half_rtt = max(x['rtt'] for x in best) / 2.0
    unc = 1.0 + max_half_rtt + spread
    return med, unc, len(best), 'agreed'


def classify_clock_offset(offset, uncertainty, core_version=None):
    cv = core_version or CORE_VERSION
    if cv not in CLOCK_VERIFIED_CORES:
        return 'unknown', f'未知 · 核心 {cv} 的握手时间容差未经本工具核实'
    if offset is None:
        return 'unknown', '未知 · 缺少可信的时间偏差证据'
    mag = abs(offset)
    lo = max(0.0, mag - uncertainty)
    hi = mag + uncertainty
    if lo > CLOCK_MAX_SEC:
        return 'critical', f'严重 · 当前核心允许两端相差最多 {int(CLOCK_MAX_SEC)} 秒'
    if mag >= CLOCK_WARN_SEC or hi >= CLOCK_WARN_SEC:
        return 'warn', f'预警 · 接近或触及 {int(CLOCK_WARN_SEC)}/{int(CLOCK_MAX_SEC)} 秒边界'
    return 'ok', f'正常 · 在当前核心 {int(CLOCK_MAX_SEC)} 秒容差范围内'


def assess_clock(*, offline=False, force_external=False):
    wall, _ = _clock_now()
    utc_text = datetime.fromtimestamp(wall, tz=timezone.utc).strftime('%Y-%m-%d %H:%M:%S UTC')
    tz_text = _clock_tz_name()
    local = collect_local_clock()

    https_samples, https_errors = [], []
    https_status = 'skipped'
    https_offset = None
    https_unc = 0.0
    https_count = 0

    need_https = (not offline) and (local['offset'] is None or force_external)
    if need_https:
        https_samples, https_errors = probe_https_clock()
        https_offset, https_unc, https_count, https_status = _cluster_https_samples(https_samples)

    offset = None
    uncertainty = 0.0
    confidence = 'unknown'
    source_desc = ''
    conflict = False
    notes = list(local['notes'])

    if local['offset'] is not None:
        if https_status == 'agreed' and abs(local['offset'] - https_offset) > max(5.0, local['uncertainty'] + https_unc + 3.0):
            conflict = True
            confidence = 'conflict'
            source_desc = f"本地 {local['source']} 与 {https_count} 个 HTTPS 来源冲突"
            notes.append(f"本地估计 {local['offset']:+.1f}s，外部参考 {https_offset:+.1f}s，请人工复核")
        else:
            offset = local['offset']
            uncertainty = local['uncertainty']
            confidence = 'high'
            source_desc = local['source']
    elif https_status == 'agreed':
        offset = https_offset
        uncertainty = https_unc
        confidence = 'high'
        source_desc = f'{https_count} 个 HTTPS 来源一致'
    elif https_status == 'single':
        confidence = 'low'
        source_desc = f'仅 1 个 HTTPS 来源可用（约 {https_offset:+.0f} 秒，可信度不足）'
    elif https_status == 'conflict':
        conflict = True
        confidence = 'conflict'
        source_desc = f'{https_count} 个 HTTPS 来源结果冲突'
    elif need_https:
        if any(r == 'tls' for _, r in https_errors):
            notes.append('HTTPS 探测遇到 TLS 证书校验错误（系统时间偏差过大也可能导致证书时间校验失败）')
        source_desc = '无法获取外部参考时间'
    else:
        source_desc = '离线模式，未进行外部探测' if offline else '缺少本地偏差数值'

    level, risk_text = classify_clock_offset(offset, uncertainty)
    if conflict:
        level = 'unknown'
        risk_text = '未知 · 本地与外部时间参考存在冲突，请复核'
    elif confidence == 'low':
        level = 'unknown'
        risk_text = '未知 · 仅单个外部来源，证据不足'

    if not local['running']:
        sync_text = '未检测到运行中的同步服务' + (f"（已安装未运行：{', '.join(local['installed'])}）" if local['installed'] else '')
    else:
        sync_text = f"运行中：{', '.join(local['running'])}" + (' · 已同步' if local['synced'] else ' · 未确认同步')

    if offset is None:
        offset_text = f'未知（{source_desc}）'
    else:
        direction = '快' if offset > 0 else '慢'
        mag = abs(offset)
        if mag < 1.0:
            offset_text = f'偏差小于 1 秒（{source_desc}）'
        else:
            approx = '约 ' if 'HTTPS' in source_desc else ''
            offset_text = f'本机{direction}{approx}{mag:.0f} 秒（{source_desc}）'

    if level == 'critical':
        advice = '运行 tbsx clock fix，校时后用原节点重新连接'
    elif level == 'warn':
        advice = '建议尽快复核系统时间，必要时运行 tbsx clock fix'
    elif level == 'ok' and not local['running']:
        advice = '当前时间偏差正常，但缺少持续时间同步服务，建议按需运行 tbsx clock fix'
    elif level == 'ok':
        advice = '无需调整系统时间'
    else:
        advice = '无法确认偏差；可检查网络或运行 timedatectl / chronyc tracking 复核'

    return {
        'utc': utc_text,
        'tz': tz_text,
        'sync_text': sync_text,
        'offset': offset,
        'uncertainty': uncertainty,
        'offset_text': offset_text,
        'confidence': confidence,
        'level': level,
        'risk_text': risk_text,
        'advice': advice,
        'notes': notes,
        'local': local,
        'offline': offline,
    }


def print_clock_report(report, *, compact=False):
    color = {'ok': '32', 'warn': '33', 'critical': '1;31', 'unknown': '33'}.get(report['level'], '33')
    if compact:
        print(f"  系统时间    {report['utc']}  ·  {report['tz']}")
        print(f"  偏差估计    {report['offset_text']}")
        print('  握手风险    ' + paint(report['risk_text'], color))
        if report['level'] != 'ok' or not report['local']['running']:
            print(f"  建议        {report['advice']}")
        return
    print(f"  系统时间    {report['utc']}  （时区：{report['tz']}）")
    print(f"  时间同步    {report['sync_text']}")
    print(f"  偏差估计    {report['offset_text']}")
    print('  握手风险    ' + paint(report['risk_text'], color))
    for n in report['notes']:
        print(f'  说明        {n}')
    print(f"  建议        {report['advice']}")
    print('  检查范围    未测量客户端时钟，未验证云安全组和实际握手')


def clock_status(offline=False, strict=False):
    with working('检查系统时间与同步状态'):
        report = assess_clock(offline=offline)
    print_clock_report(report)
    if strict and report['level'] in ('warn', 'critical', 'unknown'):
        raise Error(f"时钟状态未通过严格检查：{report['risk_text']}")
    return report


CHRONY_CONF = Path('/etc/chrony/chrony.conf')
CHRONY_SNIPPET = Path('/etc/chrony/conf.d/99-tsubasa-x-client.conf')


def _os_id():
    try:
        return platform.freedesktop_os_release().get('ID', '').lower()
    except (AttributeError, OSError):
        return ''


def _apt_plan_removes(pkg):
    rc, out, err = _probe_cmd('apt-get', '-s', 'install', '--no-install-recommends', pkg, timeout=20)
    if rc != 0:
        raise Error(f'apt-get 安装计划检查失败：{(err or out).strip()[:200]}')
    removed = []
    for line in out.splitlines():
        if line.startswith('Remv '):
            parts = line.split()
            if len(parts) > 1:
                removed.append(parts[1])
    return removed


def _chrony_unit_name():
    for unit in ('chrony', 'chronyd'):
        inst, act = _service_state(unit)
        if inst or act:
            return unit
    return 'chrony'


def _wait_chrony_source(attempts=10, interval=1.0):
    for idx in range(attempts):
        rc_t, out_t, _ = _probe_cmd('chronyc', '-n', 'tracking', timeout=3)
        rc_s, out_s, _ = _probe_cmd('chronyc', '-n', 'sources', timeout=3)
        if rc_t == 0 and rc_s == 0:
            tr = _parse_chrony_tracking(out_t)
            src = _parse_chrony_sources(out_s)
            if tr and tr['usable'] and src['selected']:
                return tr, src
        if idx + 1 < attempts:
            time.sleep(interval)
    return None, None


def _write_chrony_client_snippet():
    if not CHRONY_CONF.is_file():
        return None
    conf_text = CHRONY_CONF.read_text(encoding='utf8', errors='replace')
    if 'confdir /etc/chrony/conf.d' not in conf_text:
        return None
    if CHRONY_SNIPPET.exists() or CHRONY_SNIPPET.is_symlink():
        return None
    CHRONY_SNIPPET.parent.mkdir(parents=True, exist_ok=True)
    atomic(CHRONY_SNIPPET, MARK + '\nport 0\n', 0o644)
    return str(CHRONY_SNIPPET)


def clock_fix(*, yes=False, offline=False):
    report = clock_status(offline=offline)
    local = report['local']
    if report['level'] == 'ok' and local['running'] and local['synced']:
        print('  系统时间已同步且偏差正常，无需修改。')
        return False

    running_svcs = set(local['running'])
    installed_svcs = set(local['installed'])
    has_chrony = any(s.startswith('chrony') for s in installed_svcs) or bool(shutil.which('chronyc'))
    has_timesyncd = 'systemd-timesyncd' in installed_svcs
    other_ntp = [s for s in installed_svcs if s in ('ntpd', 'ntp', 'openntpd', 'ntpsec')]

    # Never install a second NTP daemon or touch another NTP server's config.
    if other_ntp:
        print(f"  检测到已有时间服务：{', '.join(other_ntp)}。为避免冲突，不自动安装或替换配置。")
        print('  请检查现有 NTP 服务状态与上游可达性（UDP 123），校时后用原节点重新连接。')
        return False

    os_id = _os_id()
    can_apt = (not OPENRC) and os_id in ('debian', 'ubuntu') and bool(shutil.which('apt-get')) and bool(shutil.which('systemctl'))

    plan = []
    mode = ''
    if has_chrony and not has_timesyncd:
        mode = 'reuse-chrony'
        unit = _chrony_unit_name()
        if not any(s.startswith('chrony') for s in running_svcs):
            plan.append(f'启动并设为开机自启：{unit}')
        plan.append('等待 chrony 选中有效外部时间源，必要时执行 chronyc makestep 并验证同步')
    elif has_timesyncd and 'systemd-timesyncd' in running_svcs and not has_chrony:
        mode = 'reuse-timesyncd'
        plan.append('复用现有 systemd-timesyncd，执行 timedatectl set-ntp true 并等待同步')
    elif not installed_svcs and can_apt:
        mode = 'install-chrony'
        removed = _apt_plan_removes('chrony')
        if removed:
            raise Error(f"安装 chrony 将卸载现有软件包（{', '.join(removed)}），已停止自动安装。")
        plan.append('通过 apt-get 安装 chrony（仅客户端，写入专属 port 0 配置片段，不开放 NTP 服务端口）')
        plan.append('启用 chrony 开机自启，等待外部时间源，必要时执行 chronyc makestep 并验证')
    else:
        print('  当前平台或现有时间服务组合不支持自动修复。')
        if OPENRC:
            print('  Alpine 手动建议：apk add chrony && rc-update add chronyd default && rc-service chronyd start')
        elif has_timesyncd and not ('systemd-timesyncd' in running_svcs):
            print('  手动建议：systemctl enable --now systemd-timesyncd && timedatectl set-ntp true')
        else:
            print('  手动建议：安装并启用系统自带 chrony / systemd-timesyncd，确保 UDP 123 出站可达。')
        return False

    print('\n  拟执行操作：')
    for step in plan:
        print(f'    - {step}')
    print('  风险提示：系统级时间跳变可能影响定时任务、数据库、日志与活跃会话。')
    print('  本操作不会重启 Tsubasa 节点，也不会修改节点配置或设备密钥。')

    if not yes:
        if not interactive_tty():
            print('  非交互环境缺少 --yes 确认参数，未执行任何修改。')
            return False
        if not confirm('确认执行上述校时操作？', default=False):
            print('  已取消，未执行任何修改。')
            return False

    changes = {'mode': mode, 'installed_pkg': [], 'snippets': [], 'services': []}
    if mode == 'install-chrony':
        with working('安装并配置 chrony'):
            run('apt-get', 'update', timeout=120)
            run('apt-get', 'install', '--no-install-recommends', '-y', 'chrony', timeout=180)
            changes['installed_pkg'].append('chrony')
            snippet = _write_chrony_client_snippet()
            if snippet:
                changes['snippets'].append(snippet)
            unit = _chrony_unit_name()
            run('systemctl', 'enable', '--now', unit, timeout=30)
            if snippet:
                run('systemctl', 'restart', unit, timeout=30)
            changes['services'].append(unit)
    elif mode == 'reuse-chrony':
        unit = _chrony_unit_name()
        if not any(s.startswith('chrony') for s in running_svcs):
            if OPENRC:
                run('rc-service', unit, 'start', timeout=30)
            else:
                run('systemctl', 'enable', '--now', unit, timeout=30)
            changes['services'].append(unit)
    elif mode == 'reuse-timesyncd':
        run('timedatectl', 'set-ntp', 'true', timeout=20)
        for _ in range(8):
            rc, out, _ = _probe_cmd('timedatectl', 'show', timeout=3)
            if rc == 0 and _parse_timedatectl(out)['synced']:
                break
            time.sleep(1.0)
        after = assess_clock(offline=True)
        print_clock_report(after)
        if not after['local']['synced']:
            raise Error('systemd-timesyncd 尚未完成同步，请检查 UDP 123 出站可达性与虚拟化权限。')
        print('  ✓ 时间同步已启用。请用原节点重新连接测试握手与双向流量。')
        return True

    if BASE.is_dir():
        with contextlib.suppress(OSError):
            write_json(BASE / 'clock-fix.json', changes)

    with working('等待 chrony 获取外部时间源'):
        tr, src = _wait_chrony_source()
    if not tr or not src:
        raise Error('chrony 未选中有效外部时间源，未执行跳时。请检查 UDP 123 出站可达性或虚拟化时钟权限。')

    if abs(tr['offset']) > 2.0:
        rc, out, err = _probe_cmd('chronyc', 'makestep', timeout=10)
        if rc != 0:
            raise Error(f'chronyc makestep 执行失败（可能缺少虚拟化校时权限）：{(err or out).strip()[:200]}')

    with working('验证时钟同步结果'):
        rc_w, out_w, err_w = _probe_cmd('chronyc', 'waitsync', '12', '2', '0', '5', timeout=70)
    if rc_w != 0:
        raise Error(f'chrony 同步验证未通过：{(err_w or out_w).strip()[:200]}。请检查网络与 chronyc sources。')

    after = assess_clock(offline=True)
    print_clock_report(after)
    if after['level'] != 'ok':
        raise Error('校时后状态仍未达到正常，请检查 chronyc tracking 与 chronyc sources。')
    print('  ✓ 校时完成，Tsubasa 节点与设备密钥未改动。')
    print('  请使用原节点重新连接，通过设备会话与双向流量确认恢复。')
    if changes['snippets'] or changes['installed_pkg']:
        print('  说明：已发生的系统时间跳变不可撤销；卸载 Tsubasa-X 不会卸载系统时间服务。')
        if changes['snippets']:
            print(f"  如需还原客户端配置片段，可删除 {changes['snippets'][0]} 后重启 chrony。")
    return True


def clock_menu_interactive():
    rep = clock_status(offline=False)
    if rep['level'] == 'ok' and rep['local']['running'] and rep['local']['synced']:
        return False
    if interactive_tty() and confirm('是否进入时间同步修复向导（默认否）？', default=False):
        return clock_fix(yes=False)
    return False


# Temporary read-only connection troubleshooting (tbsx debug).
_LOG_ALLOW_WORDS = (
    'tsubasa-tun', 'started', 'listening', 'server', 'multi=', 'peers',
    'reload', 'session', 'handshake', 'wire protocol', 'timestamp', 'clock',
    'error', 'failed', 'timeout', 'refused', 'warning',
)


def sanitize_debug_text(text, secrets_list=()):
    s = str(text or '')
    for secret in secrets_list:
        if secret and len(secret) >= 2:
            s = s.replace(secret, '<redacted>')
    s = re.sub(r'tsubasa://\S+', 'tsubasa://<redacted>', s)
    s = re.sub(r'(?i)(password|token|secret|key)\s*[:=]\s*\S+', r'\1=<redacted>', s)
    s = re.sub(r'\b[0-9a-fA-F]{32,}\b', '<hex>', s)
    s = re.sub(r'\b(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?\b', '<ip>', s)
    s = re.sub(r'\[?[0-9a-fA-F:]{3,}\]?(?::\d{1,5})?(?=\s|$|,)', lambda m: '<ip6>' if ':' in m.group(0) and len(m.group(0)) > 5 else m.group(0), s)
    s = re.sub(r'\b(?:[a-zA-Z0-9-]+\.)+[a-zA-Z]{2,}\b', '<domain>', s)
    return s


def _read_iface_stats(iface):
    base = Path('/sys/class/net') / iface / 'statistics'
    if not base.is_dir():
        return None
    out = {}
    for name in ('rx_packets', 'tx_packets', 'rx_bytes', 'tx_bytes', 'rx_dropped', 'tx_dropped'):
        try:
            out[name] = int((base / name).read_text().strip())
        except (OSError, ValueError):
            return None
    return out


def _read_fw_input_counter(instance_id):
    rc, out, _ = _probe_cmd('iptables', '-w', '5', '-t', 'filter', '-L', 'INPUT', '-v', '-n', '-x', timeout=5)
    if rc != 0:
        return None
    tag = f'tsubasa-x:{instance_id}'
    pkts, byt = 0, 0
    found = False
    for line in out.splitlines():
        if tag in line:
            parts = line.split()
            if len(parts) >= 2 and parts[0].isdigit() and parts[1].isdigit():
                pkts += int(parts[0])
                byt += int(parts[1])
                found = True
    return {'packets': pkts, 'bytes': byt} if found else None


def _read_recent_sanitized_logs(instance_id, d, lines=12):
    secrets_list = [d.get('name', ''), d.get('host', '')]
    if 'key' in d:
        secrets_list.append(d['key'])
    for dev in d.get('devices', ()):
        secrets_list.extend((dev.get('name', ''), dev.get('key', ''), dev.get('ip', '')))
    if OPENRC:
        log_file = LOG_DIR / (instance_id + '.log')
        if not log_file.is_file():
            return []
        try:
            raw_lines = log_file.read_text(encoding='utf8', errors='replace').splitlines()[-lines:]
        except OSError:
            return []
    else:
        rc, out, _ = _probe_cmd('journalctl', '--no-pager', '-u', service(instance_id), '-n', str(lines), '-o', 'cat', timeout=5)
        if rc != 0:
            return []
        raw_lines = out.splitlines()
    safe = []
    for line in raw_lines:
        low = line.lower()
        if any(w in low for w in _LOG_ALLOW_WORDS):
            safe.append(sanitize_debug_text(line, secrets_list))
    return safe[-8:]


def _capture_udp_summary(dev, port_range, seconds):
    if not shutil.which('tcpdump'):
        return {'available': False, 'reason': '未安装 tcpdump（不会自动安装）'}
    lo, hi = port_range.start, port_range.stop - 1
    expr = f'udp port {lo}' if lo == hi else f'udp portrange {lo}-{hi}'
    cmd = ['tcpdump', '-n', '-q', '-l', '-i', dev, expr]
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, errors='replace', stdin=subprocess.DEVNULL)
    inbound, outbound = 0, 0
    port_pat = re.compile(r'\.(\d+)\s*>\s*\S+\.(\d+):')
    stop_ev = threading.Event()

    def reader():
        nonlocal inbound, outbound
        try:
            assert proc.stdout is not None
            for line in proc.stdout:
                m = port_pat.search(line)
                if not m:
                    continue
                sp, dp = int(m.group(1)), int(m.group(2))
                if lo <= dp <= hi:
                    inbound += 1
                if lo <= sp <= hi:
                    outbound += 1
                if stop_ev.is_set():
                    break
        except Exception:
            pass

    t = threading.Thread(target=reader, daemon=True)
    t.start()
    interrupted = False
    try:
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            if proc.poll() is not None:
                break
            time.sleep(min(0.25, max(0.0, deadline - time.monotonic())))
    except KeyboardInterrupt:
        interrupted = True
    finally:
        stop_ev.set()
        with contextlib.suppress(OSError):
            proc.terminate()
        try:
            proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            with contextlib.suppress(OSError):
                proc.kill()
            with contextlib.suppress(Exception):
                proc.wait(timeout=2)
        if proc.stdout is not None:
            with contextlib.suppress(OSError):
                proc.stdout.close()
        t.join(timeout=1.5)
    return {'available': True, 'inbound': inbound, 'outbound': outbound, 'interrupted': interrupted}


def _snapshot_debug(d):
    i = d['id']
    pid = ''
    with contextlib.suppress(FAILURES):
        pid = main_pid(i)
    users = live_users(d) if 'devices' in d else None
    sessions = sum(r['sessions'] for r in users.values()) if users is not None else None
    up = sum(r['bytes_from_client'] for r in users.values()) if users is not None else None
    down = sum(r['bytes_to_client'] for r in users.values()) if users is not None else None
    iface = _read_iface_stats(interface(i))
    fw = _read_fw_input_counter(i)
    return {
        'pid': pid,
        'users': users,
        'sessions': sessions,
        'up': up,
        'down': down,
        'iface': iface,
        'fw': fw,
    }


def _classify_debug_observation(before, after, capture):
    restarted = bool(before['pid'] and after['pid'] and before['pid'] != after['pid'])
    if restarted:
        return '无法直接比较（观察期间服务进程发生重启）'
    # Check session & byte counters if control plane available.
    if before['up'] is not None and after['up'] is not None:
        d_up = after['up'] - before['up']
        d_down = after['down'] - before['down']
        if d_up < 0 or d_down < 0:
            return '无法直接比较（统计计数器发生重置）'
        if after['sessions'] and d_up > 0 and d_down > 0:
            return '双向业务流量增长'
        if after['sessions']:
            return '已有会话，等待业务流量'
    # If capture ran, use observed UDP direction.
    if capture and capture.get('available'):
        in_p, out_p = capture['inbound'], capture['outbound']
        if in_p == 0:
            return '观察期未见入站'
        if out_p == 0:
            return '有入站未见出站'
        return '双向 UDP 但未观察到会话'
    # Without capture, only use firewall INPUT counter to detect zero inbound.
    if before['fw'] and after['fw']:
        d_fw = after['fw']['packets'] - before['fw']['packets']
        if d_fw < 0:
            return '无法直接比较（防火墙计数发生重置）'
        if d_fw == 0:
            return '观察期未见入站（按本机防火墙入站计数）'
        return '观察期有防火墙入站命中，但未见会话（未开启 --capture，无法确认出站方向）'
    return '未知（缺少控制接口或抓包依据，无法判断 UDP 方向）'


def debug_node(d, *, seconds=30, capture=False, offline=False, interactive=False):
    need(5 <= seconds <= 300, '观察时长须在 5 至 300 秒之间')
    i = d['id']
    if interactive:
        print('  现在开始观察，请用客户端连接一次并访问网页（按 Ctrl+C 可提前结束）。\n')

    # 1. Start summary
    try:
        core_ver = output(CORE, '-version')
    except FAILURES:
        core_ver = f'tsubasa-tun {CORE_VERSION}（版本读取失败）'
    print(f'  核心版本    {core_ver}')
    clock_rep = assess_clock(offline=offline)
    print_clock_report(clock_rep, compact=True)

    try:
        st = state_of(i)
    except FAILURES as e:
        st = f'未知（{sanitize_debug_text(e)}）'
    sync_ok = True
    try:
        in_sync(d)
    except FAILURES:
        sync_ok = False
    print(f"  运行状态    实例 {i} · {st} · 配置一致性：{'正常' if sync_ok else '有外部修改'}")

    port_range = ports(d['ports'])
    try:
        sockets = occupied()
        pid = main_pid(i)
        matched = sum(1 for p in port_range if pid and any(f'pid={pid},' in row for row in sockets.get(p, ())))
        print(f"  端口监听    UDP {d['ports']} · 归属当前进程 {matched}/{len(port_range)} 个端口（PID: {pid or '无'}）")
    except FAILURES:
        print(f"  端口监听    UDP {d['ports']} · 未知")

    if 'devices' not in d:
        print('  控制接口    旧核心/单设备模式不支持设备统计，已降级为只读基础观察。')

    before = _snapshot_debug(d)
    cap_result = None
    interrupted = False
    if capture:
        try:
            dev = wan()
            cap_result = _capture_udp_summary(dev, port_range, seconds)
            interrupted = bool(cap_result.get('interrupted'))
        except FAILURES as e:
            cap_result = {'available': False, 'reason': sanitize_debug_text(e)}
    else:
        try:
            deadline = time.monotonic() + seconds
            while time.monotonic() < deadline:
                time.sleep(min(0.25, max(0.0, deadline - time.monotonic())))
        except KeyboardInterrupt:
            interrupted = True

    after = _snapshot_debug(d)
    verdict = _classify_debug_observation(before, after, cap_result)
    restarted = bool(before['pid'] and after['pid'] and before['pid'] != after['pid'])

    print('\n  ── 观察结果' + ('（已由 Ctrl+C 提前结束）' if interrupted else f'（{seconds} 秒）') + ' ──')
    if before['up'] is not None and after['up'] is not None and not restarted:
        d_up, d_down = after['up'] - before['up'], after['down'] - before['down']
        if d_up >= 0 and d_down >= 0:
            print(f"  本实例会话  观察前 {before['sessions']} → 观察后 {after['sessions']}（当前活跃会话）")
            print(f"  本实例流量  观察期增量 ↑ {display_bytes(d_up)}  ↓ {display_bytes(d_down)}（本次运行累计 ↑ {display_bytes(after['up'])} ↓ {display_bytes(after['down'])}）")
        else:
            print('  本实例流量  无法直接比较（统计计数器重置）')
    elif restarted:
        print('  本实例流量  无法直接比较（观察期间服务进程重启）')
    else:
        print('  本实例流量  未知（控制接口不可用）')

    if before['iface'] and after['iface'] and not restarted:
        rx_d = after['iface']['rx_dropped'] - before['iface']['rx_dropped']
        tx_d = after['iface']['tx_dropped'] - before['iface']['tx_dropped']
        print(f"  网卡丢包    {interface(i)} 观察期增量 rx_drop={rx_d} tx_drop={tx_d}（接口累计 rx={after['iface']['rx_dropped']} tx={after['iface']['tx_dropped']}）")
    else:
        print(f'  网卡丢包    {interface(i)} 未知')

    if before['fw'] and after['fw']:
        d_pkts = after['fw']['packets'] - before['fw']['packets']
        if d_pkts >= 0:
            print(f"  防火墙入站  本实例规则观察期增量 {d_pkts} 包（规则累计 {after['fw']['packets']} 包）")
        else:
            print('  防火墙入站  无法直接比较（规则计数重置）')
    else:
        print('  防火墙入站  未知')

    if cap_result is not None:
        if cap_result.get('available'):
            print(f"  UDP 抓包    观察期汇总：入站 {cap_result['inbound']} 包 · 出站 {cap_result['outbound']} 包（仅计数，不含载荷与地址）")
        else:
            print(f"  UDP 抓包    未启用（{cap_result.get('reason', '不可用')}）")

    print(f'  综合判定    {verdict}')
    if clock_rep['level'] in ('warn', 'critical'):
        print('  重点提示    检测到系统时间偏差风险，可能直接导致握手超时，请先运行 tbsx clock fix。')
    print('  判定边界    防火墙命中不等于进程已读包；UDP 双向不等于握手成功；单次超时不能直接认定密钥错误或运营商封锁。')

    logs = _read_recent_sanitized_logs(i, d)
    if logs:
        print('\n  最近脱敏日志（白名单过滤）：')
        for row in logs:
            print('    ' + row)
    return {'verdict': verdict, 'clock': clock_rep['level'], 'interrupted': interrupted}


def bbr_version():
    path = Path('/sys/module/tcp_bbr/version')
    if path.exists():
        return path.read_text().strip()
    return '未知'


def check_bbr():
    # This path must not modprobe or change sysctls on Enter.
    with working('检查 TCP 拥塞控制与 BBR 版本'):
        current = output('sysctl','-n',TCP)
        available = output('sysctl','-n','net.ipv4.tcp_available_congestion_control').split()
        version = bbr_version()
    print(f'\n  当前 TCP   {current}     BBR 模块版本   {version}')
    if 'bbr' not in available or not re.fullmatch(r'3(?:\.\d+)*',version):
        print('  未确认支持 BBRv3，保持原设置。此项不影响线路启动。')
        print('  若接受系统自带的 BBR，可单独执行 tbsx bbr enable。')
    elif current == 'bbr':
        print('  已在使用 BBRv3，无需更改。')
    elif confirm('启用 BBRv3 + FQ？这会修改全机 TCP 和默认队列。'):
        bbr('auto')
    else:
        print('  已跳过优化，未修改系统参数。')


def set_sys(values):
    for key in (QUEUE,TCP):
        value = values[key]
        need(re.fullmatch('[a-zA-Z0-9_-]{1,50}',value), '无法解析系统网络参数')
        run('sysctl','-w',key+'='+value)
        need(output('sysctl','-n',key) == value, f'{key} 回读失败')


def bbr(action):
    state = BASE / 'bbr.json'
    current = {key:output('sysctl','-n',key) for key in (TCP,QUEUE)}
    if action == 'status':
        print(f"系统 TCP：{current[TCP]} · 默认队列：{current[QUEUE]} · BBR 模块版本：{bbr_version()}")
        return
    target = {TCP:'bbr',QUEUE:'fq'}
    content = MARK + '\n' + ''.join(f'{k} = {v}\n' for k,v in target.items())
    if action == 'restore':
        need(state.exists() and BBR_CONF.is_file() and BBR_CONF.read_text() == content, '没有完整的托管 BBR 备份或文件被外部改动')
        need(current == target, '系统参数已被外部改变，拒绝覆盖，请人工核对')
        try:
            set_sys(read_json(state))
            BBR_CONF.unlink()
        except Exception:
            set_sys(current)
            raise
        state.unlink()
        print('已还原网络参数')
        return
    if state.exists():
        print('已有 BBR 备份。修改前请先检查当前状态，必要时 tbsx bbr restore。')
        return
    need(not BBR_CONF.exists() and not BBR_CONF.is_symlink(), '发现非本工具管理的 sysctl 文件')
    if shutil.which('modprobe'):
        run('modprobe','tcp_bbr', allowed=(0,1))
    version = bbr_version()
    if 'bbr' not in output('sysctl','-n','net.ipv4.tcp_available_congestion_control').split():
        print('内核未提供 BBR，跳过。不更换内核。')
        return
    if action == 'auto' and not re.fullmatch(r'3(?:\.\d+)*', version):
        print(f'BBR 模块版本：{version}，不能确认 v3，未修改。若接受现有 BBR，执行 tbsx bbr enable。')
        return
    if shutil.which('modprobe'):
        run('modprobe','sch_fq',allowed=(0,1))
    write_json(state,current)
    try:
        set_sys(target)
        atomic(BBR_CONF,content,0o644)
    except Exception:
        set_sys(current)
        state.unlink()
        raise
    print(f'系统 TCP 默认 bbr（模块版本：{version}），默认队列 fq；不替换已有网卡队列。')


def backup():
    folder = BASE / 'backups'
    folder.mkdir(mode=0o700,exist_ok=True)
    file = folder / (time.strftime('%Y%m%d-%H%M%S')+'-'+secrets.token_hex(3)+'.json')
    items = [{'line':d,'online':running(i),'boot':enabled(i)} for i,d in records().items()]
    write_json(file, {'format':1,'core':CORE_VERSION,'items':items})
    print(f'已备份全部线路（含密钥，勿公开）：{file}')
    return file


def restore(file):
    data = read_json(Path(file))
    compatible = data['core']==CORE_VERSION or (CORE_VERSION in WIRE_V2 and data['core'] in WIRE_V2)
    need(data['format'] == 1 and compatible and isinstance(data['items'],list), '备份版本不匹配')
    need(len(data['items']) <= 1, '多节点备份不能在单节点版恢复，未写入任何数据。')
    lines = records()
    pending = []
    for item in data['items']:
        d = validate(item['line'])
        need(('devices' in d)==(CORE_VERSION in WIRE_V2), '备份的设备模式与运行核心不匹配')
        need(type(item['online']) is bool and type(item['boot']) is bool, '备份状态无效')
        if lines.get(d['id']) == d:
            continue
        need(not lines, ONE_ONLY)
        if 'profile' not in d and 'devices' not in d:
            print('  旧版备份将按统一地址 10.9.0.2/24、FEC 开启恢复。原客户端配置需要更新。')
            d = {**d, 'profile':PROFILE, 'fec':True}
            item = {**item, 'line':d}
        lines[d['id']] = d
        pending.append(item)
    if not pending:
        print('无需恢复，现有线路保持原状')
        return
    need(confirm(f'恢复 {len(pending)} 条缺失线路并按备份启停？'), '已取消')
    added = []
    try:
        for item in pending:
            change(item['line'], online=item['online'],boot=item['boot'])
            added.append(item['line']['id'])
    except (Exception,KeyboardInterrupt):
        for i in reversed(added):
            remove(i)
        raise
    print('已恢复：', ', '.join(added))


def migrate(rollback=False):
    lines = records()
    need(len(lines)==1,'仅支持已有一条线路的 VPS。')
    old = next(iter(lines.values()))
    need('devices' not in old,'多设备节点不支持旧网段迁移命令')
    in_sync(old)
    path = BASE/'migration.json'
    if rollback:
        need(path.is_file(),'没有可还原的迁移记录。')
        original = validate(read_json(path))
        need('profile' not in original and old == {**original,'profile':PROFILE,'fec':True},
             '迁移后节点已更改或不再匹配，拒绝覆盖。')
        target = original
        need(not any(network(target).overlaps(net) for net in routes()), '原网段已被占用，无法还原')
    else:
        if old.get('profile') == PROFILE:
            print('  已是统一节点。请进入「设备管理与分享」。')
            return
        check_standard_net()
        target = {**old, 'profile':PROFILE, 'fec':True}
    print(f"  {old['name']}  ·  {endpoint(old)}  ·  端口、密码、自启状态不变")
    print(f"  客户端地址：{network(old)[2]}/24 → {network(target)[2]}/24，FEC：{'开' if target['fec'] else '关'}")
    need(confirm('备份并切换网段？运行中的节点将短暂断开，需同步更新客户端。'), '已取消，未改动节点。')
    backup()
    if not rollback:
        write_json(path,old)
    change(target,old)
    if rollback:
        path.unlink()
        print('  已恢复原网段，请使用原客户端配置。')
    else:
        print('  迁移完成。请进入「设备管理与分享」。回退：tbsx migrate --rollback')
        return target


def add(args):
    need(not records(), ONE_ONLY)
    default = read_json(BASE / 'installed.json').get('host')
    host = args.host or default
    if not host:
        need(not args.name or interactive_tty(), '请在 tbsx 菜单中填写服务器地址，或指定 --host')
        host = ask_host()
    name = args.name or input('  节点备注   [回车自动命名]：').strip()
    spec = args.port if args.port is not None else ('' if args.name else input('  UDP 端口或端口段 [回车自动分配连续 4 个]：').strip())
    paths = args.paths
    rate = args.rate
    if not args.name:
        if paths is None and CORE_VERSION in WIRE_V2:
            paths = int(input('  客户端并发路径 1–16 [回车 4]：').strip() or '4')
        if rate is None:
            rate = int(input('  共享 Streams 下行上限 Mbps [回车不限]：').strip() or '0')
    need(paths is None or CORE_VERSION in WIRE_V2,'旧核心管理模式暂不支持设置并发路径')
    d = new_line(name, host, spec, rate or 0, 4 if paths is None else paths)
    if getattr(args,'interactive',False):
        print(f"\n  {node_name(d)} · UDP {d['ports']} · 创建后自动启动。")
        need(confirm('放行上述 UDP 端口、启用 IPv4 转发和 NAT 并创建节点？',default=True),'已取消，未创建节点。')
    with working('创建网卡、放行端口并检查监听'):
        change(d)
    print(paint(f"\n  ✓ 节点 {d['id']} 已启动",'32')+'   '+node_name(d))
    print(f"  云安全组请放行 UDP {d['ports']}。")
    print('  分享链接、二维码和完整配置可在「设备管理与分享」查看。')
    if 'devices' in d:
        print('  默认设备 01 已创建。其他设备请单独添加，不要共用配置。')
    return d


def edit(d):
    next_d = copy.copy(d)
    for key,label in [('name','备注'),('host','服务器地址'),('ports','UDP 端口'),('mbps','Streams 下行上限 Mbps，0 不限制')]:
        text = input(f'{label} [{d[key]}]：').strip()
        if text:
            next_d[key] = int(text) if key == 'mbps' else text
    if 'devices' in d:
        next_d['paths'] = int(input(f"客户端并发路径 1–16 [{d['paths']}]：").strip() or d['paths'])
    validate(next_d)
    if next_d == d:
        print('  未作更改。')
        return
    metadata_only = server(next_d) == server(d)
    if confirm('保存配置（不重启节点）？' if metadata_only else '保存服务参数？若此节点正在运行会重启。',default=metadata_only):
        backup()
        with working('保存并核对线路'):
            change(next_d,d)
        print('已保存，请按需重新导出客户端配置。并发路径由客户端设置，不会自动同步。')
    else:
        print('  已取消，保留原配置。')


STATE = {'active':('运行中','32'), 'inactive':('已停止','33'), 'failed':('异常','31'),
         'starting':('启动中','36'), 'activating':('启动中','36'), 'stopping':('停止中','33'),
         'deactivating':('停止中','33')}


def public_node(d):
    row = {k:v for k,v in d.items() if k not in ('key','devices')}
    if 'devices' in d:
        row['device_count'] = len(d['devices'])
    return row


def line_rows():
    rows = []
    for i,d in records().items():
        state = state_of(i)
        rows.append({**public_node(d), 'state':state,'boot':enabled(i)})
    return rows


def line_view(rows, w, page=0, limit=None):
    full_list = limit is None
    online = sum(r['state']=='active' for r in rows)
    title = 'Tsubasa-X  '+VERSION
    extra = f'核心 {CORE_VERSION}   /   运行中 {online} / {len(rows)}'
    bar = paint('─'*(w-4),'36')
    lines = ['  '+paint(cell(title,w-42),'1;36')+extra if w>=68 else '  '+paint(title),
             '  '+bar]
    if w<68:
        lines.insert(1, '  '+(extra if w>=42 else f'运行中 {online} / {len(rows)}'))
    if not rows:
        return lines+['  暂无节点，请运行 tbsx add。']
    if limit is None:
        limit = len(rows)
    wide = w >= 68
    name_size = w - 53 if wide else w - 31
    if wide:
        labels = ['ID','线路备注','状态','UDP 端口','自启','FEC','限速(M)']
        sizes = [4,name_size,9,14,6,5,8]
        lines.append('  '+paint(''.join(cell(s,n) for s,n in zip(labels,sizes)).rstrip(),'1'))
    for x in rows[page*limit:(page+1)*limit]:
        state, color = STATE.get(x['state'],('未知','33'))
        name = x['name']
        if wide:
            values = [x['id'],name,state,x['ports'],'开' if x['boot'] else '关','开' if x['fec'] else '关',str(x['mbps'] or '不限')]
            parts = [cell(s,n) for s,n in zip(values,sizes)]
            parts[2] = paint(parts[2],color)
            lines.append('  '+''.join(parts).rstrip())
        elif w >= 42:
            lines.append(f"  {x['id']:<4}{cell(name,name_size)}  {paint(cell(state,8),color)}{x['ports']}")
        else:
            lines.extend(['  '+x['id']+'  '+cell(name,w-9).rstrip(),f"  {paint(state,color)}  {x['ports']}"])
        if not wide and full_list:
            lines.append(f"  自启 {'开' if x['boot'] else '关'}  FEC {'开' if x['fec'] else '关'}  限速 {x['mbps'] or '不限'}")
    if len(rows)>limit:
        lines.append(f'  {page+1}/{(len(rows)+limit-1)//limit}  [ 上页  ] 下页')
    return lines


def list_lines(as_json=False):
    rows = line_rows()
    if as_json:
        print(json.dumps(rows,ensure_ascii=False))
    else:
        print('\n'.join(line_view(rows,width())))


def details(d):
    i = d['id']
    state,color = STATE.get(state_of(i),('未知','33'))
    print(f"  {i}  {d['name']}    {paint(state,color)}\n")
    for field,value in [('服务器',d['host']),('UDP 端口',d['ports']),('隧道网段',str(network(d))),
                        ('设备模式',f"{len(d['devices'])}/64 · 默认 {d['paths']} 路" if 'devices' in d else '单设备'),
                        ('隧道网卡',interface(i)),('开机自启','开启' if enabled(i) else '关闭'),
                        ('FEC 修复','开启' if d['fec'] else '关闭'),('下行限速',str(d['mbps'])+' Mbps' if d['mbps'] else '不限')]:
        print('  '+cell(field,14)+value)


def uninstall():
    need(not records() and not list(BASE.glob('*.rules')), '请先备份并逐条删除线路，再卸载管理器')
    need(not (BASE/'bbr.json').exists(), '请先 tbsx bbr restore')
    need((OPENRC or UNIT.read_text()==SERVICE) and BIN.is_file() and not BIN.is_symlink()
         and BIN.read_bytes().startswith(b'#!/usr/bin/python3 -I\n# Tsubasa-X managed CLI'), '文件有外部变化，停止卸载')
    if LEGACY_BIN.exists():
        need(LEGACY_BIN.is_file() and not LEGACY_BIN.is_symlink()
             and LEGACY_BIN.read_bytes() == alias_script().encode(), '兼容命令入口有变化，停止卸载')
    if OPENRC:
        need(not any(INIT_DIR.glob('tsubasa-x-*')), '仍有 OpenRC 服务文件，请先核实')
    need(confirm('卸载 Tsubasa-X 与托管核心？备份目录仍保留。'), '已取消')
    if not OPENRC:
        UNIT.unlink()
        run('systemctl','daemon-reload')
    for other,hashes in BINARY_HASHES.items():
        if other==CORE_VERSION:
            continue
        spare = LIB/other/'tsubasa-tun'
        if not spare.parent.is_symlink() and not spare.is_symlink() and spare.is_file() and digest(spare.read_bytes()) in hashes.values():
            spare.unlink()
            with contextlib.suppress(OSError):
                spare.parent.rmdir()
    CORE.unlink()
    for folder in (CORE.parent,LIB):
        with contextlib.suppress(OSError):
            folder.rmdir()
    (BASE / 'installed.json').unlink()
    BIN.unlink()
    if LEGACY_BIN.exists():
        LEGACY_BIN.unlink()
    print(f'已卸载。备份仍在 {BASE}。')


def interactive_tty():
    return sys.stdin.isatty() and sys.stdout.isatty()


def show_export(d, kind, *, guided=False, device=None):
    x = select_device(d,device)
    if kind == 'config':
        if guided:
            print('  首次使用：将下方完整内容保存为 yamabiko.toml，放在客户端程序旁。')
            print('  已有配置请先备份。只有网卡地址、FEC 和路径设置相符时才可直接追加链接。\n')
        print(client(d,device),end='')
        return
    uri = link(d,device)
    dev_label = f"{x['id']}  {x['name']}" if x.get('name') else x['id']
    note = f"设备 {dev_label} · {x['ip']}/24"
    if 'devices' in d:
        extra = []
        if d['paths'] > 1:
            extra.append(f"yamabiko 导入后默认 1 路（如需 {d['paths']} 路请导出完整 TOML）")
        if d['paths']>8:
            extra.append('Marmot 2.9.28 最多导入 8 路')
        if not d['fec']:
            extra.append('当前节点关闭了 FEC，官方客户端请使用完整 TOML')
        warning = '链接内含密码，请勿公开。其他终端请另加设备。'
        if extra:
            warning += ' ' + '；'.join(extra) + '。'
    else:
        warning = '链接内含密码，请勿公开。当前节点仍是 Wire v1，请使用对应旧版客户端和完整 TOML。'
    if guided:
        print('  '+note+'\n  '+warning+'\n')
    else:
        print('含密码，勿公开。'+note+'。'+warning,file=sys.stderr)
    if kind == 'link':
        print(uri)
    else:
        need(shutil.which('qrencode'), '未安装 qrencode，改选分享链接即可，无需安装其他工具。')
        subprocess.run(['qrencode','-t','ANSIUTF8'],input=uri,text=True,check=True)


def quick_export(d,device=None):
    """Post-commit UI only: a cancelled/failed export never undoes a working node."""
    if not interactive_tty():
        return False
    heading('导出设备配置')
    print('  1  显示分享链接    选中即显示（每台终端请使用各自设备）')
    print('  2  显示二维码      需要 qrencode 和可识别链接的扫码工具')
    print('  3  显示完整 TOML   使用指定的网卡地址、并发路径和 FEC')
    print('  0  返回            稍后可在「设备管理与分享」导出')
    choices = {'1':'link','2':'qr','3':'config'}
    try:
        while True:
            pick = input('\n  请选择 [回车跳过]：').strip()
            if pick in ('','0'):
                return False
            if pick not in choices:
                print('  请输入 1、2、3 或 0。')
                continue
            if pick == '2' and not shutil.which('qrencode'):
                print('  未安装 qrencode，可输入 1 查看链接。')
                continue
            kind = choices[pick]
            if kind != 'link' and not confirm('内容包含密码。确认在当前终端显示？'):
                return False
            show_export(d,kind,guided=True,device=device)
            return True
    except (KeyboardInterrupt,EOFError):
        return False
    except FAILURES as e:
        print('  节点未受影响，导出未完成：',e)
        return True


def dispatch(a):
    cmd = a.cmd
    if cmd == 'update-ui':
        return update_ui()
    if cmd == 'install':
        return install(a)
    if cmd == 'clock':
        if a.action == 'status':
            if getattr(a, 'interactive', False):
                return clock_menu_interactive()
            return clock_status(offline=getattr(a,'offline',False), strict=getattr(a,'strict',False))
        if a.action == 'fix':
            return clock_fix(yes=getattr(a,'yes',False), offline=getattr(a,'offline',False))
        raise Error('未知的 clock 子命令')
    need((BASE/'installed.json').exists(), '尚未安装，请先运行安装入口')
    if cmd=='device':
        return device_action(a)
    if cmd=='check-update':
        return check_update()
    if cmd=='update':
        return update_manager()
    if cmd=='rollback-ui':
        return rollback_ui()
    if cmd in ('upgrade-core','rollback-core'):
        return switch_core(cmd=='rollback-core',getattr(a,'archive',None))
    if cmd in ('list','status'):
        return list_lines(a.json)
    if cmd == 'add':
        d = add(a)
        if getattr(a,'interactive',False) or not a.name:
            quick_export(d)
        return d
    if cmd == 'migrate':
        d = migrate(a.rollback)
        if d and getattr(a,'interactive',False):
            quick_export(d)
        return d
    if cmd == 'guide':
        lines = records()
        need(len(lines)==1, '请刷新菜单后重试。')
        d = next(iter(lines.values()))
        need(d.get('profile')==PROFILE or 'devices' in d,'请先执行 tbsx migrate。')
        need(len(d.get('devices',[]))<=1,'请在「设备管理与分享」选择设备后导出。')
        print('  已有统一配置：粘贴链接，点「添加」后再点「保存」。')
        print('  旧 exits 需先转为 nodes。如需保留并发路数，请选完整 TOML。')
        return quick_export(d)
    if cmd == 'firewall':
        with lock('network',wait=True):
            return firewall(a.action)
    if cmd == 'bbr':
        if getattr(a,'interactive',False) and a.action == 'auto':
            return check_bbr()
        return bbr(a.action)
    if cmd == 'backup':
        return backup()
    if cmd == 'restore':
        return restore(a.file)
    if cmd == 'uninstall':
        return uninstall()
    if cmd == 'doctor':
        try:
            preflight()
        except FAILURES:
            print('  基础预检未通过；下方为当前系统时间诊断（也可单独运行 tbsx clock status）：')
            with contextlib.suppress(Exception):
                clock_status(offline=getattr(a,'offline',False))
            raise
        print(output(CORE,'-version'), '· 默认出口',wan())
        bbr('status')
        clock_report = clock_status(offline=getattr(a,'offline',False))
        firewall('check')
        for d in records().values():
            in_sync(d)
            if running(d['id']):
                healthy(d)
        if getattr(a,'strict_clock',False) and clock_report['level'] in ('warn','critical','unknown'):
            raise Error(f"时钟状态未通过严格检查：{clock_report['risk_text']}")
        print('本地检查结束，未验证云安全组和客户端连通性。')
        return
    if a.id is None:
        lines = records()
        need(len(lines)==1, '未找到唯一节点，请先执行 tbsx list。')
        d = next(iter(lines.values()))
    else:
        d = get(a.id)
    i = d['id']
    if cmd == 'edit':
        edit(d)
    elif cmd == 'debug':
        return debug_node(
            d,
            seconds=getattr(a, 'seconds', 30),
            capture=getattr(a, 'capture', False),
            offline=getattr(a, 'offline', False),
            interactive=getattr(a, 'interactive', False),
        )
    elif cmd == 'del':
        need(confirm(f"删除 {i} {d['name']} 并撤销该线路规则？"), '已取消')
        backup()
        remove(i)
        print('已删除',i)
    elif cmd == 'reset':
        if 'devices' in d:
            x = select_device(d)
            return device_action(argparse.Namespace(action='reset',device=x['id'],interactive=getattr(a,'interactive',False)))
        need(confirm('重置密码后旧客户端将无法连接，确认？'), '已取消')
        backup()
        updated = {**d,'key':secrets.token_hex(32)}
        change(updated,d)
        print('已重置。请替换客户端原条目，勿重复添加同名节点。')
        if getattr(a,'interactive',False) and updated.get('profile')==PROFILE:
            quick_export(updated)
    elif cmd in ('stop','restart','start'):
        action = {'start':'启动','stop':'停止','restart':'重启'}[cmd]
        with working(f'正在{action}线路 {i}'):
            if cmd != 'start':
                stop(i)
            if cmd != 'stop':
                start(d)
        print(paint(f'  ✓ 线路 {i} 已{action}','32'))
    elif cmd in ('enable','disable'):
        system(cmd,i)
        print('已更新开机自启，不改变当前运行状态。')
    elif cmd == 'config' and a.out:
        text = client(d,a.device)
        with Path(a.out).open('x',encoding='utf8') as f:
            f.write(text)
        print('已保存：',a.out)
    elif cmd in ('config','link','qr'):
        show_export(d,cmd,guided=getattr(a,'interactive',False),device=a.device)
    elif cmd == 'info':
        if getattr(a,'interactive',False):
            return details(d)
        info = dict(public_node(d),tun=interface(i),running=running(i),boot=enabled(i))
        if 'devices' in d:
            info['devices'] = [{k:x[k] for k in ('id','name','ip','enabled')} for x in d['devices']]
        else:
            info['client'] = str(network(d)[2])+'/24'
        print(json.dumps(info,ensure_ascii=False,indent=2))
    elif cmd == 'log':
        log_cmd = ['tail','-n','60','-f',str(LOG_DIR/(i+'.log'))] if OPENRC else ['journalctl','--no-pager','-u',service(i),'-n','60','-f']
        subprocess.run(log_cmd,check=True)


def parser():
    p = argparse.ArgumentParser(prog='tbsx',description='土拨鼠X（Tsubasa-X）· 一机一节点，直接运行打开中文菜单')
    p.add_argument('--version',action='version',version=VERSION+' / core '+CORE_VERSION)
    sub = p.add_subparsers(dest='cmd')
    for cmd in ('install','add'):
        s = sub.add_parser(cmd)
        s.add_argument('--host')
        s.add_argument('--name')
        s.add_argument('--port')
        s.add_argument('--rate',type=int,help='Streams 下行上限 Mbps')
        s.add_argument('--paths',type=int,choices=range(1,17),help='客户端并发路径，默认 4')
        if cmd == 'install':
            s.add_argument('--install-only',action='store_true')
            s.add_argument('--accept-rc',action='store_true')
            s.add_argument('--archive',help='使用本地官方压缩包，仍须通过固定摘要校验')
            s.add_argument('--bbr',action='store_true',help='仅在确认 BBRv3 时启用系统级 bbr + fq')
    for cmd in ('list','status'):
        sub.add_parser(cmd).add_argument('--json',action='store_true')
    for cmd in ('edit','del','reset','info','start','stop','restart','enable','disable','config','link','qr','log','_up','_down'):
        s = sub.add_parser(cmd)
        if cmd in ('link','qr','config','info'):
            s.add_argument('id',type=ident,nargs='?')
        else:
            s.add_argument('id',type=ident)
        if cmd == 'config':
            s.add_argument('--out',help='以 0600 新建文件，不覆盖已有文件')
        if cmd in ('config','link','qr'):
            s.add_argument('--device',type=ident,help='设备编号')
        if cmd in ('link','qr'):
            s.add_argument('--enhanced',action='store_true',help=argparse.SUPPRESS)  # Beta.1 alias; now the default
    devices = sub.add_parser('device').add_subparsers(dest='action',required=True)
    for action in ('list','add','rename','reset','enable','disable','del'):
        s = devices.add_parser(action)
        if action not in ('list','add'):
            s.add_argument('device',type=ident)
        if action in ('add','rename'):
            s.add_argument('--name')
    sub.add_parser('upgrade-core').add_argument('--archive')
    sub.add_parser('firewall').add_argument('action',choices=['check','fix'],nargs='?',default='check')
    sub.add_parser('bbr').add_argument('action',choices=['status','auto','enable','restore'],nargs='?',default='status')
    sub.add_parser('restore').add_argument('file')
    sub.add_parser('migrate').add_argument('--rollback',action='store_true',help='还原未经修改的已迁移节点')
    doc = sub.add_parser('doctor', help='检查依赖、核心、时钟与防火墙；联网复核会访问 Cloudflare/Google/Apple 的 HTTPS HEAD，可加 --offline 关闭')
    doc.add_argument('--offline', action='store_true', help='仅检查本机时钟与同步服务，不发起外部 HTTPS 探测')
    doc.add_argument('--strict-clock', action='store_true', help='时钟预警、严重或未知时返回非零退出码')
    dbg = sub.add_parser('debug', help='只读临时连接排查（默认不抓包、不写原始日志、输出脱敏）')
    dbg.add_argument('id', type=ident, nargs='?', help='节点 ID（单节点可省略）')
    dbg.add_argument('--seconds', type=int, default=30, help='观察时长（5–300 秒，默认 30）')
    dbg.add_argument('--capture', action='store_true', help='显式启用 tcpdump 限时统计 UDP 入站/出站包数（仅汇总，不输出载荷或地址）')
    dbg.add_argument('--offline', action='store_true', help='时钟摘要仅检查本机，不发起外部 HTTPS 探测')
    clk = sub.add_parser('clock', help='系统时间诊断与修复；联网复核访问 cloudflare.com、google.com、apple.com，可加 --offline 关闭').add_subparsers(dest='action', required=True)
    clk_st = clk.add_parser('status', help='只读检查系统时间与握手风险')
    clk_st.add_argument('--offline', action='store_true', help='仅读取本机状态，不发起外部 HTTPS 探测')
    clk_st.add_argument('--strict', action='store_true', help='时钟非正常时返回非零退出码')
    clk_fx = clk.add_parser('fix', help='显式确认后修复系统时间同步（不重启 Tsubasa 节点）')
    clk_fx.add_argument('--yes', action='store_true', help='非交互环境下明确确认允许安装/启动同步服务并可能跳时')
    clk_fx.add_argument('--offline', action='store_true', help='初始诊断不发起外部 HTTPS 探测')
    for cmd in ('backup','uninstall','update-ui','guide','check-update','update','rollback-ui','rollback-core'):
        sub.add_parser(cmd)
    return p


def execute(a):
    if a.cmd in ('_up','_down'):
        # The parent CLI may be waiting for systemctl; hooks must not take its lock.
        need(os.getenv('RC_SVCNAME') == service(a.id) if OPENRC else os.getenv('INVOCATION_ID'), '内部命令仅供服务管理器调用')
        with lock('network',wait=True):
            return net_up(get(a.id)) if a.cmd=='_up' else net_down(a.id)
    if a.cmd in ('log', 'debug') or (a.cmd == 'clock' and getattr(a,'action',None) == 'status'):
        return dispatch(a)
    with lock('manager'):
        if a.cmd not in ('update-ui','install') and (BASE/'installed.json').exists():
            meta = read_json(BASE/'installed.json')
            need(meta['version']==VERSION and meta['core']==CORE_VERSION,'版本已变化，请退出并重新执行 tbsx')
            if hasattr(a,'expected_node'):
                need(record_fingerprint(records())==a.expected_node,'节点或设备已被另一终端修改，请刷新后重试。')
        return dispatch(a)


FAILURES = (Error, OSError, ValueError, KeyError, TypeError, http.client.HTTPException, subprocess.SubprocessError, tarfile.TarError)


MENU_TITLES = {'1':'节点管理', '2':'设备管理与分享', '3':'系统 TCP 设置',
               '4':'检查更新', '5':'更多操作'}
MENU_CONFIRM = {
    'stop':'停止节点？所有设备将断开。', 'restart':'重启节点？所有设备将短暂断开。',
    'qr':'显示含密码的二维码？',
    'config':'显示含密码的完整配置？', 'firewall fix':'修复缺失的防火墙规则？',
    'bbr enable':'启用系统自带 BBR + FQ？将修改全机 TCP 和默认队列。',
    'bbr restore':'恢复原来的全机 TCP 和默认队列？',
}


def menu_choices(section, rows, d):
    if not section:
        choices = {key:(title, key) for key,title in MENU_TITLES.items()}
        if not d:
            choices['1'] = ('创建节点','add')
        return choices
    if section == '1':
        if not d:
            return {'1':('创建节点','add')}
        boot = rows[0]['boot']
        choices = {'1':('查看节点详情','info'), '2':('修改节点配置','edit'),
                   '3':('启动节点','start'), '4':('停止节点','stop'), '5':('重启节点','restart'),
                   '6':('关闭开机自启','disable') if boot else ('开启开机自启','enable'),
                   '7':('查看运行日志','log'), '8':('删除节点','del')}
        if 'profile' not in d and 'devices' not in d:
            choices['9'] = ('迁移网段','migrate')
        return choices
    if section == '2':
        if not d:
            return {}
        choices = {'1':('添加设备','device add'), '2':('获取分享链接','link'),
                   '3':('获取二维码','qr'), '4':('导出完整配置','config'),
                   '5':('修改设备备注','device rename'), '6':('重置设备密码','device reset'),
                   '7':('启用 / 停用设备','device toggle'), '8':('删除设备','device del')}
        if 'devices' not in d:
            choices = {k:choices[k] for k in (('2','3','4') if 'profile' in d else ('4',))}
            choices['6'] = ('重置节点密码','reset')
        return choices
    if section == '3':
        return {'1':('查看 BBR 状态','bbr status'), '2':('启用系统 BBR + FQ','bbr enable'),
                '3':('还原网络设置','bbr restore')}
    if section == '4':
        return {'1':('检查更新与说明','check-update'), '2':('更新管理脚本','update'),
                '3':('升级协议核心','upgrade-core'), '4':('回滚协议核心','rollback-core'),
                '5':('回滚管理脚本','rollback-ui')}
    return {'1':('备份配置','backup'), '2':('恢复配置','restore'), '3':('系统诊断','doctor'),
            '4':('检查防火墙','firewall check'), '5':('修复防火墙','firewall fix'),
            '6':('卸载 Tsubasa-X','uninstall'), '7':('时间同步','clock status'),
            '8':('连接排查','debug')}


def menu_system():
    try:
        system = platform.freedesktop_os_release()['PRETTY_NAME']
    except (AttributeError, OSError, KeyError):
        system = platform.system()
    lines = [f'{system} · {platform.machine()} · {platform.release()}']
    with contextlib.suppress(OSError):
        tcp = Path('/proc/sys/net/ipv4/tcp_congestion_control').read_text().strip()
        queue = Path('/proc/sys/net/core/default_qdisc').read_text().strip()
        lines.append(f'TCP  {tcp}  ·  默认队列 {queue}')
    return lines


def menu_overview(section, rows, d):
    if section == '4':
        notes = ['选 1 查询 GitHub · 不自动升级']
        if CORE_VERSION==OLD_CORE:
            notes.append(WIRE_WARNING)
        elif CORE_VERSION==PREVIOUS_CORE:
            notes.append(f'选 3 可升级到 {TARGET_CORE} · Wire v2 兼容，保留所有设备。')
        return [*version_lines(),*notes]
    if section == '3':
        return [*menu_system(), '仅调整系统 TCP，不更换内核。', 'BBR 不等于已确认 BBRv3。']
    if section == '5':
        return []
    if section == '2':
        if not d:
            return ['请先回到主菜单，选 1 创建节点。']
        if 'devices' not in d:
            return ['当前为单设备节点。', '升级说明见「检查更新」。']
        return device_lines(d)
    lines = [] if section else [*version_lines(), *menu_system()]
    if not d:
        return lines + ['暂无节点 · 选 1 创建节点']
    row = rows[0]
    state = STATE.get(row['state'], ('未知','33'))[0]
    lines += [f"节点  {d['name']}", f"{state} · 自启{'开' if row['boot'] else '关'}",
              f"UDP   {d['ports']} · FEC {'开' if d['fec'] else '关'}"]
    if d.get('devices'):
        lines.append(f"默认并发  {d.get('paths',4)} 路")
        try:
            lines.append(usage_summary(d))
        except FAILURES:
            lines.append('设备统计暂不可用')
    else:
        lines.append('单设备模式' if 'devices' not in d else '尚未添加设备')
    return lines


def menu_wrap(line,w):
    # Keep full version/update notices readable on narrow SSH screens.
    line = line.strip()
    while line:
        size = 0
        for i,c in enumerate(line):
            size += 2 if unicodedata.east_asian_width(c) in 'FW' else 1
            if size > w-2:
                break
        else:
            i = len(line)
        yield '  '+line[:i]
        line = line[i:].lstrip()


def menu_dashboard(section, choices, overview, w, h, page):
    title = MENU_TITLES.get(section, 'Tsubasa-X · 土拨鼠 X')
    bar = '  '+paint('─'*(w-4),'36')
    actions = []
    for key,(label,cmd) in choices.items():
        caution = cmd in MENU_CONFIRM or cmd in ('del','device del','device reset','uninstall','reset')
        actions.append('  '+paint(key, '33' if caution else '36')+'  '+cell(label,w-5).rstrip())
    actions.append('  '+paint('0','36')+'  '+('返回主菜单' if section else '退出脚本'))
    lines = ['  '+paint(title)]
    table = section=='2' and '1' in choices and overview
    if table:
        lines.append(overview[0])
        overview = overview[1:]
    groups = []
    for line in overview:
        # Keep a device's traffic with its name when the table spans several screens.
        if not (table and groups and line.strip().startswith('↑')):
            groups.append([])
        groups[-1].extend(menu_wrap(line,w))
    room = max(1, h-len(actions)-len(lines)-2)
    if sum(map(len,groups))>room:
        pages = [[]]
        for group in groups:
            if pages[-1] and len(pages[-1])+len(group)>room-1:
                pages.append([])
            pages[-1].extend(group)
        page %= len(pages)
        lines.extend(pages[page])
        lines.append(f'  {page+1}/{len(pages)}  [ 上页  ] 下页')
    else:
        page = 0
        for group in groups:
            lines.extend(group)
    return '\n'.join([*lines,bar,*actions]),page


def draw_dashboard(text,first):
    # A short one-time reveal on interactive SSH terminals. No artificial progress.
    redraw()
    if not first or not terminal() or (os.getenv('TBSX_NO_ANIMATION') or os.getenv('TSUX_NO_ANIMATION')):
        print(text)
        return
    for line in text.splitlines():
        print(line,flush=True)
        time.sleep(.012)


def menu_action(p, cmd, rows, d):
    args = cmd.split()
    export = cmd in ('link','config','qr')
    if export or cmd in ('info','edit','start','stop','restart','enable','disable','log','del','reset','debug'):
        need(len(rows)==1 and d, '请先创建节点。')
        args.append(rows[0]['id'])
    if (export and d.get('devices')) or (args[0]=='device' and cmd not in ('device add','device list')):
        devices = d.get('devices',[])
        need(devices,'请先添加设备。')
        value = None
        if len(devices)>1:
            value = input('  设备 ID [回车返回]：').strip()
            if not value:
                return False
        device = select_device(d,value)
        print(f"  设备 {device['id']}  {device['name']}")
        if cmd == 'device toggle':
            args[1] = 'disable' if device['enabled'] else 'enable'
        if export:
            args.append('--device')
        args.append(device['id'])
    if cmd == 'restore':
        path = input('  备份路径 [回车返回]：').strip()
        if not path:
            return False
        args.extend(['--',path])
    if cmd in MENU_CONFIRM and not confirm(MENU_CONFIRM[cmd]):
        print('  已取消，未执行操作。')
        return False
    if cmd == 'log':
        print('  按 Ctrl+C 停止查看日志，不会停止节点。')
    a = p.parse_args(args)
    a.interactive = True
    a.expected_node = record_fingerprint({d['id']:d} if d else {})
    result = execute(a)
    return cmd in ('uninstall','update','upgrade-core','rollback-core','rollback-ui') and result is not False


def menu(p):
    section, page, first = '',0,True
    with screen():
        while True:
            with working('刷新状态'):
                rows = line_rows()
                d = records().get(rows[0]['id']) if rows else None
                choices = menu_choices(section,rows,d)
                overview = menu_overview(section,rows,d)
            text,page = menu_dashboard(section,choices,overview,width(),shutil.get_terminal_size().lines,page)
            draw_dashboard(text,first)
            first = False
            try:
                pick = input('  选择 [回车刷新] › ').strip()
            except (KeyboardInterrupt,EOFError):
                return
            if not pick:
                continue
            if pick in ('[',']'):
                page += 1 if pick==']' else -1
                continue
            if pick=='0':
                if not section:
                    return
                section,page = '',0
                continue
            try:
                need(pick in choices,'请输入菜单中的编号。')
                title,cmd = choices[pick]
                if not section and cmd in MENU_TITLES:
                    section,page = pick,0
                    continue
                if section!='2':
                    redraw()
                heading(title)
                if menu_action(p,cmd,rows,d):
                    if interactive_tty():
                        input('\n  按回车退出，重新运行 tbsx 使用当前版本 … ')
                    return
            except FAILURES as e:
                print(paint('  提示：','33'),e)
            except (KeyboardInterrupt,SystemExit):
                print('\n  已中断。')
            try:
                input('\n  按回车返回菜单 … ')
            except (KeyboardInterrupt,EOFError):
                return


def main():
    if sys.platform=='linux' and os.geteuid()==0 and (BASE/'installed.json').is_file():
        select_core(read_json(BASE/'installed.json')['core'])
    p = parser()
    a = p.parse_args()
    if a.cmd == 'clock' and getattr(a,'action',None) == 'status':
        os.environ['PATH'] = '/usr/sbin:/usr/bin:/sbin:/bin'
        os.environ['LC_ALL'] = 'C.UTF-8'
        execute(a)
        return
    need(sys.platform == 'linux' and os.geteuid()==0, '请在 Linux VPS 使用 sudo 或 root 运行')
    os.environ['PATH'] = '/usr/sbin:/usr/bin:/sbin:/bin'
    os.environ['LC_ALL'] = 'C.UTF-8'
    os.umask(0o077)
    if a.cmd != 'install':
        need(BASE.is_dir() and not BASE.is_symlink() and BASE.stat().st_uid==0 and BASE.stat().st_mode & 0o077 == 0, '需要 root 私有的 /etc/tsubasa-x（0700）')
    elif BASE.exists():
        need(BASE.is_dir() and not BASE.is_symlink() and BASE.stat().st_uid==0 and BASE.stat().st_mode & 0o077 == 0, '需要 root 私有的 /etc/tsubasa-x（0700）')
    if a.cmd:
        execute(a)
    else:
        menu(p)


if __name__ == '__main__':
    try:
        main()
    except FAILURES as e:
        sys.exit('Tsubasa-X：'+str(e))
    except (EOFError,KeyboardInterrupt):
        sys.exit('已取消。')
TBSX_PY_END
/usr/bin/python3 -I -B "$work/tbsx.py" "$@"
if [ "$open_menu" = yes ]; then /usr/local/bin/tbsx; fi
# stdin now points at the terminal; never read the next keystrokes as shell code.
exit 0
}
main "$@"
