#!/bin/sh
# Tsubasa-X | generated from build.py and tbsx.py. No remote script loading.
set -eu
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
umask 077
fail() { echo "Tsubasa-X：$*" >&2; exit 1; }
main() {
if [ "${1:-}" = --help ]; then
    echo 'sh install.sh [--host HOST] [--name NAME] [--port 15300-15307] [--bbr] [--install-only] [--archive PATH] [--accept-rc]'
    echo 'sh install.sh --update-ui   从旧版更新管理器（升级到 tbsx），不动核心和线路。'
    echo '交互式安装 Tsubasa-X 测试版。--accept-rc 表示明确同意安装候选版。'
    exit 0
fi
[ "$(uname -s)" = Linux ] || fail '请在 Linux VPS 上运行，不是在本地电脑上运行。'
[ "$(id -u)" = 0 ] || fail '请先切换到 root（sudo -i 或 su -），再粘贴安装命令。'
if [ ! -t 0 ] && ( : </dev/tty ) 2>/dev/null; then exec </dev/tty; fi
if [ "${1:-}" = --update-ui ]; then
    [ "$#" = 1 ] && [ -t 0 ] || fail '菜单更新只能在交互式终端单独执行。'
    if [ ! -f /etc/tsubasa-x/installed.json ] || { [ ! -x /usr/local/bin/tbsx ] && [ ! -x /usr/local/bin/tsux ]; }; then
        fail '未找到旧版管理器。首次安装请去掉 --update-ui。'
    fi
    set -- update-ui
else
if [ "$#" -eq 0 ]; then
    [ -t 0 ] || fail '请在交互式 SSH 终端运行，或保存脚本并指定安装参数。'
    if [ -f /etc/tsubasa-x/installed.json ] && [ -x /usr/local/bin/tbsx ]; then
        echo '已安装，进入现有管理菜单（不会重装或升级）。'
        exec /usr/local/bin/tbsx
    elif [ -f /etc/tsubasa-x/installed.json ] && [ -x /usr/local/bin/tsux ]; then
        echo '检测到旧版 tsux，进入现有管理菜单（不会自动升级）。'
        exec /usr/local/bin/tsux
    fi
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
if [ ! -c /dev/net/tun ]; then modprobe tun 2>/dev/null || :; fi
[ -c /dev/net/tun ] || fail '找不到 TUN 虚拟网卡设备，请到 VPS 控制台启用 TUN，或联系服务商。'
missing=0
for cmd in ss ip iptables sysctl; do command -v "$cmd" >/dev/null || missing=1; done
ip -j -4 route show default >/dev/null 2>&1 || missing=1
if [ ! -x /usr/bin/python3 ] || [ "$missing" = 1 ] || [ ! -s /etc/ssl/certs/ca-certificates.crt ]; then
    echo '  需要补齐 Python、网络工具和 CA 证书。'
    while :; do
        printf '  安装缺失依赖？ [Y/n · 回车默认 Y] '
        read -r answer || fail '未收到确认，请使用交互式终端。'
        case "$answer" in
            ''|y|Y|yes|YES|是) break;;
            n|N|no|NO|否) fail '已取消安装。';;
            *) echo '  请输入 Y 或 N，或回车继续。';;
        esac
    done
    if [ "$init" = OpenRC ]; then
        apk add --no-cache python3 iproute2 iptables ca-certificates || fail 'apk 安装失败，请检查 Alpine main 软件源和网络。'
    else
        command -v apt-get >/dev/null || fail '请手动安装 python3、iproute2、iptables、procps、ca-certificates。'
        apt-get update
        apt-get install --no-install-recommends -y python3 iproute2 iptables procps ca-certificates
    fi
fi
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
import contextlib
import copy
import hashlib
import hmac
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
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import unicodedata
from urllib.parse import quote
from urllib.request import urlopen

VERSION = '0.1.0-rc.6'
RC2_SHA256 = '9f5d26372fdbe92a1e134fc7496658cc66ca494dbbab26c8d2656e407f667f0d'
RC3_SHA256 = '8250b85e3c03b36f9d7e0734d8d2f643808351951c5fa8746bd239bb520321bc'
RC4_SHA256 = '19c1e1174a26a2ef122ffb85444c51f549f9a8c9af07d599a7fc6283316e4746'
RC5_SHA256 = '72992ae1225dd688a18d50cb69206e0a4d44c4d41ad68ba8fe28675b00240b48'
PROFILE = 'tun-v1'
STANDARD_NET = ipaddress.ip_network('10.9.0.0/24')
ONE_ONLY = '每台 VPS 只管理一个节点。请用菜单 3 修改现有节点；要增加节点，请在另一台 VPS 安装。'
CORE_VERSION = '301.01'
HASHES = {
    'amd64': '274b2393b4927811ea13f1f74b99970e4a4fa29a35f280607067046c38089b7e',
    'arm64': 'dd73f3ab2891d03f1506cc93346db0f5e918f7cbc4fe3a1a2921595fd4543ebe',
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
    with (BASE / (name + '.lock')).open('a') as fd:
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
    need(isinstance(d, dict) and set(d)-{'profile'} == {'id','name','host','ports','key','mbps','fec'}, '线路记录格式不符')
    if 'profile' in d:
        need(d['profile'] == PROFILE and d['fec'] is True, '统一节点要求 tun-v1 配置并开启 FEC')
    need(ident(d['id']) == d['id'], 'ID 格式错误')
    need(isinstance(d['name'], str) and re.fullmatch(r'[\w .()\-]{1,48}', d['name']) and d['name'].strip(), '备注限 1–48 个中英文、数字、空格、点、括号、短横线和下划线')
    hostname(d['host'])
    need(port_text(ports(d['ports'])) == d['ports'], '端口格式错误')
    need(type(d['mbps']) is int and 0 <= d['mbps'] <= 100000, '限速为 0–100000 Mbps，0 不限速')
    need(type(d['fec']) is bool and isinstance(d['key'], str) and re.fullmatch('[0-9a-f]{64}', d['key']), '线路密钥或 FEC 数据损坏')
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


def server(d):
    validate(d)
    addr = network(d)[1]
    rate = f'max-rate = "{d["mbps"]}M"\n' if d['mbps'] else ''
    # Network hooks own NAT and forwarding; never let a second component undo them.
    return f'''{MARK}
mode = "server"
transport = "udp"
listen = "0.0.0.0:{d['ports']}"
tun = "{interface(d['id'])}"
tun-addr = "{addr}/24"
password = "{d['key']}"
gateway = false
streams = true
fec = {str(d['fec']).lower()}
obfs = true
cc = false
{rate}'''


def endpoint(d):
    return f"{d['host']}:{ports(d['ports']).start}"


def client(d):
    validate(d)
    if d.get('profile') == PROFILE:
        credentials = f'nodes = ["{link(d)}"]\nactive = "{node_name(d)}"'
    else:
        credentials = f'password = "{d["key"]}"\nexits = ["{d["name"]}={endpoint(d)}"]'
    return f'''# yamabiko · {d['name']} · 私密配置，请勿公开
{credentials}
tun-addr = "{network(d)[2]}/24"
control = "127.0.0.1:9301"
transport = "udp"

[fec]
enabled = {str(d['fec']).lower()}

[obfs]
enabled = true

[streams]
tcp = true
udp = false
'''


def link(d):
    validate(d)
    need(d.get('profile') == PROFILE, '旧网段不能直接混入新节点，请先执行 tbsx migrate，或用菜单 7 导出原配置。')
    return f"tsubasa://{d['key']}@{endpoint(d)}?transport=udp&obfs=tls#{quote(node_name(d), safe='')}"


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


def check_ports(interval, lines, skip=None):
    for i, other in lines.items():
        if i != skip and set(interval).intersection(ports(other['ports'])):
            raise Error(f"端口与线路 {i}（{other['ports']}）重叠，已停止的线路同样保留端口")


def bind_check(interval):
    with contextlib.ExitStack() as stack:
        for port in interval:
            sock = stack.enter_context(socket.socket(socket.AF_INET, socket.SOCK_DGRAM))
            try:
                sock.bind(('0.0.0.0', port))
            except OSError as e:
                raise Error(f'UDP {port} 无法绑定：{e}') from e


def auto_ports(lines):
    lo, hi = map(int, Path('/proc/sys/net/ipv4/ip_local_port_range').read_text().split())
    taken = set(occupied()) | set(range(lo,hi+1))
    for d in lines.values():
        taken.update(ports(d['ports']))
    for s in Path('/proc/sys/net/ipv4/ip_local_reserved_ports').read_text().strip().split(','):
        if s:
            low, _, high = s.partition('-')
            taken.update(range(int(low), int(high or low)+1))
    choices = list(range(15000, 65529, 8))
    secrets.SystemRandom().shuffle(choices)
    for a in choices:
        span = range(a, a+8)
        if taken.isdisjoint(span):
            try:
                bind_check(span)
                return port_text(span)
            except Error:
                continue
    raise Error('未找到连续 8 个可用 UDP 端口，请手动指定')


def routes():
    entries = json.loads(output('ip','-j','-4','route','show','table','all'))
    return [ipaddress.ip_network(x['dst'], strict=False) for x in entries
            if x.get('dst') not in (None,'default','0.0.0.0/0')]


def new_line(name, host, port='', rate=0):
    need(not records(), ONE_ONLY)
    check_standard_net()
    spec = port_text(ports(port)) if port else auto_ports({})
    return validate(dict(id='01', name=name.strip() or 'Tsu-X', host=host, ports=spec,
                         key=secrets.token_hex(32), mbps=rate, fec=True, profile=PROFILE))


def persist(d):
    text = server(d)
    atomic(BASE / (d['id']+'.toml'), text)
    write_json(BASE / (d['id']+'.json'), d)


def in_sync(d):
    file = BASE / (d['id']+'.toml')
    need(file.is_file() and file.read_bytes() == server(d).encode(), '服务配置有外部修改，不自动覆盖；请先备份并核对')


def healthy(d):
    i = d['id']
    for _ in range(20):
        pid = main_pid(i)
        if pid.isdigit() and int(pid) and running(i):
            sockets = occupied()
            if (Path('/sys/class/net') / interface(i)).exists() and all(
                    any(f'pid={pid},' in row for row in sockets.get(p, [])) for p in ports(d['ports'])):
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
    for ext in ('.toml','.json'):
        (BASE / (ident(i)+ext)).unlink(missing_ok=True)


def change(d, old=None, online=True, boot=True):
    validate(d)
    i = d['id']
    lines = records()
    if old is None:
        need(not lines, ONE_ONLY)
        need(d.get('profile') == PROFILE, '旧版单节点备份需先转换为统一配置')
        check_standard_net()
    elif old.get('profile') != d.get('profile'):
        need(len(lines)==1, ONE_ONLY)
        if d.get('profile') == PROFILE:
            check_standard_net()
    need(lines.get(i) == old, '磁盘记录已改变，请重新操作')
    check_ports(ports(d['ports']), lines, i)
    need(not any(x['name'] == d['name'] and k != i for k,x in lines.items()), '备注重复')
    if old:
        in_sync(old)
        if server(d) == server(old):
            write_json(BASE / (i+'.json'), d)
            return
        online, boot = running(i), enabled(i)
    else:
        need(not (BASE / (i+'.toml')).exists() and not (BASE / (i+'.rules')).exists(), '发现同名资源，请检查残留')
    existing = set(ports(old['ports'])) if old and online else set()
    bind_check(set(ports(d['ports'])) - existing)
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
    member = f'tsubasa-{CORE_VERSION}-linux-{arch}/tsubasa-tun'
    with tarfile.open(fileobj=io.BytesIO(blob), mode='r:gz') as tf:
        m = tf.getmember(member)
        need(m.isfile() and 0 < m.size <= 100*1024**2, '核心包结构不符')
        binary = tf.extractfile(m).read()
        need(binary.startswith(b'\x7fELF') and len(binary) == m.size, '无效 ELF 文件')
        need(int.from_bytes(binary[18:20],'little') == {'amd64':62,'arm64':183}[arch], 'ELF 架构不匹配')
        return binary


def download(arch, local):
    filename = f'tsubasa-{CORE_VERSION}-linux-{arch}.tar.gz'
    url = f'https://github.com/AFK-in-RL/tsubasa/releases/download/v{CORE_VERSION}/{filename}'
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


def update_ui():
    marker = BASE / 'installed.json'
    need(marker.is_file() and not marker.is_symlink() and installed_command() is not None,
         '缺少受管理的安装记录或命令，不执行更新。')
    meta = read_json(marker)
    old_path = installed_command()
    old = old_path.read_bytes()
    new = Path(__file__).read_bytes()
    need(meta.get('core') == CORE_VERSION and CORE.is_file(), '核心版本不符或核心文件缺失，已停止。')
    alias_ok = (LEGACY_BIN.is_file() and not LEGACY_BIN.is_symlink()
                and LEGACY_BIN.read_bytes() == alias_script().encode())
    if meta.get('version') == VERSION and new == old and old_path == BIN and alias_ok:
        print('  已是当前版本，未修改。')
        return
    expected = {'0.1.0-rc.2':RC2_SHA256,'0.1.0-rc.3':RC3_SHA256,
                '0.1.0-rc.4':RC4_SHA256,'0.1.0-rc.5':RC5_SHA256}.get(meta.get('version'))
    need(expected and hmac.compare_digest(hashlib.sha256(old).hexdigest(), expected),
         '仅支持原版 RC.2 / RC.3 / RC.4 / RC.5。管理器版本不同或文件被修改，未覆盖。')
    lines = records()
    need(len(lines)<=1, '检测到多个旧实例。保留当前版本和所有线路；请先在旧管理器自行整理到单节点。')
    for d in lines.values():
        in_sync(d)
        if OPENRC:
            check_init(d['id'])
    need(meta.get('init') == ('openrc' if OPENRC else 'systemd'), '服务管理方式发生变化，停止更新。')
    heading('Tsubasa-X   /   更新单节点管理器')
    print(f'  {meta["version"]}  →  {VERSION}   ·   核心 {CORE_VERSION} 不变')
    print('  仅更新 tbsx 和版本记录，不改线路、不重启服务。\n')
    need(confirm('备份旧版并更新管理器？',default=True), '已取消，旧版继续可用。')
    with working('备份并校验管理器'):
        folder = BASE/'backups'/('rc'+meta['version'][-1]+'-manager')
        folder.mkdir(mode=0o700,parents=True,exist_ok=True)
        backup_name = 'tbsx' if old_path == BIN else 'tsux'
        atomic(folder/backup_name,old,0o700)
        atomic(folder/'installed.json',marker.read_bytes())
        legacy_before = LEGACY_BIN.read_bytes() if LEGACY_BIN.is_file() and not LEGACY_BIN.is_symlink() else None
        try:
            atomic(BIN,new,0o755)
            atomic(LEGACY_BIN,alias_script(),0o755)
            need(output(BIN,'--version') == f'{VERSION} / core {CORE_VERSION}', '新版自检失败')
            write_json(marker,{**meta,'version':VERSION})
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
        print('  已使用统一网段，不必迁移。选 8 查看分享链接，选 1 查看导入步骤。')
    elif lines:
        print('  原网段不变。需要与其他 VPS 共用客户端时，选 1 迁移；会先备份并要求确认。')


def install(args):
    heading('01 / 03    检查服务器')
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
    host = hostname(args.host.strip()) if args.host else ask_host()
    args.host = host
    print('\n  每台 VPS 一个节点 · 统一客户端 10.9.0.2/24 · 不接管其他服务。')
    print('  启动线路会放行 UDP、开启 IPv4 转发并添加 NAT。')
    print('  测试版仅用于授权的非商业网络，不提供租户隔离。\n')
    if not args.accept_rc:
        need(confirm('继续安装 Tsubasa-X 测试版？',default=True), '已取消')
    heading('02 / 03    安装服务端')
    binary = download(arch, args.archive)
    source = Path(__file__).read_bytes()
    created = []
    try:
        BIN.parent.mkdir(mode=0o755,exist_ok=True)
        CORE.parent.mkdir(parents=True, mode=0o700)
        files = [(CORE,binary,0o755),(BIN,source,0o755),(LEGACY_BIN,alias_script(),0o755)]
        if not OPENRC:
            files.append((UNIT,SERVICE,0o644))
        for p, data, mode in files:
            atomic(p,data,mode)
            created.append(p)
            if p == CORE:
                need(f'tsubasa-tun {CORE_VERSION} (wire protocol 1;' in output(CORE,'-version'), '核心版本或 Wire Protocol 不符')
                help_text = run(CORE,'-h')
                flags = set(re.findall(r'(?m)^\s+-(\S+)', help_text.stdout+'\n'+help_text.stderr))
                required = {'mode','config','listen','tun','tun-addr','streams','gateway','fec','obfs','cc','password','max-rate','transport'}
                need(required <= flags, '核心缺少参数：'+', '.join(sorted(required-flags)))
        if not OPENRC:
            run('systemctl','daemon-reload')
        write_json(marker, {'version':VERSION,'core':CORE_VERSION,'arch':arch,'host':host,'init':'openrc' if OPENRC else 'systemd'})
    except (Exception, KeyboardInterrupt):
        for p in reversed(created):
            p.unlink(missing_ok=True)
        for folder in (CORE.parent,LIB):
            with contextlib.suppress(OSError):
                folder.rmdir()
        if not OPENRC:
            run('systemctl','daemon-reload')
        raise
    print(paint('  ✓ 安装完成','32')+'   管理命令：tbsx')
    if args.bbr or (not args.install_only and not args.accept_rc and confirm('检查 BBRv3 支持情况（只读）？',default=True)):
        try:
            if args.bbr:
                bbr('auto')
            else:
                check_bbr()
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


def firewall_check():
    for unit in ('firewalld','nftables'):
        if OPENRC:
            active = (INIT_DIR / unit).exists() and run('rc-service',unit,'status',allowed=(0,3)).returncode == 0
        else:
            active = run('systemctl','is-active','--quiet',unit,allowed=(0,3,4)).returncode == 0
        if active:
            raise Error(f'{unit} 正在管理规则，首版不覆盖该环境。不要为安装而关闭防火墙。')
    if shutil.which('nft'):
        rules = json.loads(output('nft','-j','list','ruleset'))['nftables']
        for row in rules:
            chain = row.get('chain', {})
            if chain.get('family') in ('ip','inet') and chain.get('hook') in ('input','forward','postrouting'):
                need(chain.get('family') == 'ip' and (chain.get('table'),chain.get('name')) in
                     (('filter','INPUT'),('filter','FORWARD'),('nat','POSTROUTING')) and
                     'nf_tables' in output('iptables','--version'), '检测到独立 nftables 或混合规则，拒绝自动修改')
    for table,chain in [('filter','INPUT'),('filter','FORWARD'),('nat','POSTROUTING')]:
        output('iptables','-w','5','-t',table,'-S',chain)


def rule_specs(d, dev):
    i = d['id']
    iface = interface(i)
    src = str(network(d)[2]) + '/32'
    tag = ['-m','comment','--comment','tsubasa-x:'+i]
    return [
        ('filter','FORWARD',['-i',iface,'-o',dev,'-s',src,*tag,'-j','ACCEPT']),
        ('filter','FORWARD',['-i',dev,'-o',iface,'-d',src,'-m','conntrack','--ctstate','ESTABLISHED,RELATED',*tag,'-j','ACCEPT']),
        ('nat','POSTROUTING',['-s',src,'-o',dev,*tag,'-j','MASQUERADE']),
        ('filter','INPUT',['-i',dev,'-p','udp','--dport',d['ports'].replace('-',':'),*tag,'-j','ACCEPT']),
    ]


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
    return rule_specs(spec,dev)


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
    firewall_check()
    dev = wan()
    need(not (Path('/sys/class/net') / interface(i)).exists(), '网卡名称冲突')
    need(not any(network(d).overlaps(net) for net in routes()), '隧道网段与本机路由冲突')
    bind_check(ports(d['ports']))
    net_down(i)
    specs = rule_specs(d,dev)
    need(not any(ipt(spec,'-C') for spec in specs), '检测到未登记的同名防火墙规则，拒绝接管')
    state = {'dev':dev,'ports':d['ports']}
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
    if action == 'fix':
        firewall_check()
    missing = []
    for i in records():
        if not running(i):
            print(i, '存在残留规则，请执行 tbsx stop '+i if rules_path(i).exists() else '未运行')
            continue
        need(rules_path(i).exists(), f'{i} 无防火墙记录，请重启线路')
        specs = load_rules(i)
        if action == 'fix':
            need(specs == rule_specs(get(i),wan()), '出口或端口已变化，请重启线路')
            for spec in specs:
                if not ipt(spec,'-C'):
                    ipt(spec,'-I')
        ok = all(ipt(s,'-C') for s in specs)
        print(i, '本机规则存在' if ok else '缺少规则', '· 云安全组未验证')
        if not ok:
            missing.append(i)
    need(not missing, '请检查线路规则：'+', '.join(missing))


TCP = 'net.ipv4.tcp_congestion_control'
QUEUE = 'net.core.default_qdisc'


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
    need(data['format'] == 1 and data['core'] == CORE_VERSION and isinstance(data['items'],list), '备份版本不匹配')
    need(len(data['items']) <= 1, '多节点备份不能在单节点版恢复，未写入任何数据。')
    lines = records()
    pending = []
    for item in data['items']:
        d = validate(item['line'])
        need(type(item['online']) is bool and type(item['boot']) is bool, '备份状态无效')
        if lines.get(d['id']) == d:
            continue
        need(not lines, ONE_ONLY)
        if 'profile' not in d:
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
            print('  已是统一节点。首次配置选 7，追加到现有节点列表选 8。')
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
        print('  迁移完成。追加节点选 8，首次配置选 7。回退：tbsx migrate --rollback')
        return target


def add(args):
    need(not records(), ONE_ONLY)
    name = args.name or input('  节点备注   [回车自动命名]：').strip()
    default = read_json(BASE / 'installed.json')['host']
    spec = args.port if args.port is not None else ('' if args.name else input('  UDP 端口   [回车分配连续 8 个]：').strip())
    d = new_line(name, args.host or default, spec, args.rate)
    with working('创建网卡、放行端口并检查监听'):
        change(d)
    print(paint(f"\n  ✓ 节点 {d['id']} 已启动",'32')+'   '+node_name(d))
    print(f"  云安全组请放行 UDP {d['ports']}。")
    print('  追加节点：tbsx link    首次配置：tbsx config')
    return d


def edit(d):
    next_d = copy.copy(d)
    for key,label in [('name','备注'),('host','服务器地址'),('ports','UDP 端口'),('mbps','Streams 下行上限 Mbps，0 不限制')]:
        text = input(f'{label} [{d[key]}]：').strip()
        if text:
            next_d[key] = int(text) if key == 'mbps' else text
    validate(next_d)
    if next_d == d:
        print('  未作更改。')
        return
    metadata_only = server(next_d) == server(d)
    if confirm('保存备注或地址（不重启线路）？' if metadata_only else '保存服务参数？若此线路正在运行会重启。',default=metadata_only):
        backup()
        with working('保存并核对线路'):
            change(next_d,d)
        print('已保存，请按需重新导出客户端配置。')
    else:
        print('  已取消，保留原配置。')


STATE = {'active':('运行中','32'), 'inactive':('已停止','33'), 'failed':('异常','31'),
         'starting':('启动中','36'), 'activating':('启动中','36'), 'stopping':('停止中','33'),
         'deactivating':('停止中','33')}


def line_rows():
    rows = []
    for i,d in records().items():
        state = state_of(i)
        rows.append({**{k:v for k,v in d.items() if k!='key'}, 'state':state,'boot':enabled(i)})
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
        return lines+['  暂无线。选 1 添加线路。']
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
    for field,value in [('服务器',d['host']),('UDP 端口',d['ports']),('客户端 IP',str(network(d)[2])+'/24'),
                        ('导入模式',node_name(d) if 'profile' in d else '旧网段，请选 1 迁移'),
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


def show_export(d, kind, *, guided=False):
    if kind == 'config':
        if guided:
            print('  首次使用：将下方完整内容保存为 yamabiko.toml，放在客户端程序旁。')
            print('  已有配置请先备份。追加节点不要覆盖原文件，请改用分享链接。\n')
        print(client(d),end='')
        return
    uri = link(d)  # Legacy profiles cannot safely use a standalone link.
    if guided:
        print('  仅用于网卡模式 · 10.9.0.2/24 · FEC 开启。')
        if kind == 'link':
            print('  只复制下方 tsubasa:// 开头的整行，不要复制提示文字。\n')
    else:
        print('含密码，仅用于网卡模式 10.9.0.2/24、FEC 开启的 nodes 配置。首次请用 tbsx config。',file=sys.stderr)
    if kind == 'link':
        print(uri)
        if guided:
            print('\n  yamabiko 运行中 → 设置 → 表单 → 服务器 → 用链接添加')
            print('  每行一个链接 → 添加 → 右上角保存 → 按提示重启 → 运行页切换。')
            print('  原节点在「共用一个密码的出口」？请先转为服务器，否则会被忽略。')
    else:
        need(shutil.which('qrencode'), '未安装 qrencode，改选分享链接即可，无需安装其他工具。')
        subprocess.run(['qrencode','-t','ANSIUTF8'],input=uri,text=True,check=True)


def quick_export(d):
    """Post-commit UI only: a cancelled/failed export never undoes a working node."""
    if not interactive_tty():
        return False
    heading('导入 yamabiko')
    print('  1  显示分享链接    已有统一配置，推荐')
    print('  2  显示二维码      需要 qrencode 和可识别链接的扫码工具')
    print('  3  显示完整 TOML   首次使用，或尚未配置网卡')
    print('  0  返回主菜单      稍后也可选 8 / 9 / 7')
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
            if not confirm('内容包含密码。确认在当前终端显示？'):
                return False
            show_export(d,choices[pick],guided=True)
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
    need((BASE/'installed.json').exists(), '尚未安装，请先运行安装入口')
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
        need(d.get('profile')==PROFILE,'请先执行 tbsx migrate。')
        print('  已有统一配置：粘贴链接，点「添加」后再点「保存」。')
        print('  旧 exits 需先转为 nodes。第一次使用请选完整 TOML。')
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
        preflight()
        print(output(CORE,'-version'), '· 默认出口',wan())
        bbr('status')
        firewall('check')
        for d in records().values():
            in_sync(d)
            if running(d['id']):
                healthy(d)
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
    elif cmd == 'del':
        need(confirm(f"删除 {i} {d['name']} 并撤销该线路规则？"), '已取消')
        backup()
        remove(i)
        print('已删除',i)
    elif cmd == 'reset':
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
        with Path(a.out).open('x',encoding='utf8') as f:
            f.write(client(d))
        print('已保存：',a.out)
    elif cmd in ('config','link','qr'):
        show_export(d,cmd,guided=getattr(a,'interactive',False))
    elif cmd == 'info':
        if getattr(a,'interactive',False):
            return details(d)
        print(json.dumps({**{k:v for k,v in d.items() if k!='key'},'tun':interface(i),'client':str(network(d)[2])+'/24','running':running(i),'boot':enabled(i)},ensure_ascii=False,indent=2))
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
        s.add_argument('--rate',type=int,default=0,help='Streams 下行上限 Mbps')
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
    sub.add_parser('firewall').add_argument('action',choices=['check','fix'],nargs='?',default='check')
    sub.add_parser('bbr').add_argument('action',choices=['status','auto','enable','restore'],nargs='?',default='status')
    sub.add_parser('restore').add_argument('file')
    sub.add_parser('migrate').add_argument('--rollback',action='store_true',help='还原未经修改的已迁移节点')
    for cmd in ('doctor','backup','uninstall','update-ui','guide'):
        sub.add_parser(cmd)
    return p


def execute(a):
    if a.cmd in ('_up','_down'):
        # The parent CLI may be waiting for systemctl; hooks must not take its lock.
        need(os.getenv('RC_SVCNAME') == service(a.id) if OPENRC else os.getenv('INVOCATION_ID'), '内部命令仅供服务管理器调用')
        with lock('network',wait=True):
            return net_up(get(a.id)) if a.cmd=='_up' else net_down(a.id)
    if a.cmd == 'log':
        return dispatch(a)
    with lock('manager'):
        return dispatch(a)


FAILURES = (Error, OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError, tarfile.TarError)


ITEMS = {
    '1':('添加线路','add'), '2':('线路详情','info'), '3':('修改线路','edit'),
    '4':('启动线路','start'), '5':('停止线路','stop'), '6':('重启线路','restart'),
    '7':('完整配置','config'), '8':('分享链接','link'), '9':('二维码','qr'),
    '10':('实时日志','log'), '11':('重置密码','reset'), '12':('开启自启','enable'),
    '13':('取消自启','disable'), '14':('删除线路','del'), '15':('系统诊断','doctor'),
    '16':('修复规则','firewall fix'), '17':('检测 BBRv3','bbr auto'), '18':('撤销优化','bbr restore'),
    '19':('备份线路','backup'), '20':('恢复线路','restore'), '21':('卸载工具','uninstall'),
}
GROUPS = [('线路管理',(1,2,3,4,5,6,14)), ('连接与自启',(8,9,7,10,12,13,11)), ('系统维护',(15,16,17,18,19,20,21))]


def shortcuts(w,compact,first_label='添加节点'):
    def text(n):
        return first_label if n == 1 else ITEMS[str(n)][0]
    def entry(n):
        number = paint(f'{n:>2}', '33' if n in (11,14,21) else '36')
        return number+'  '+text(n)
    if compact:
        cols = max(1,min(3,(w-2)//16))
        items = [1,8,7,2,3,15]
        return ['  '+'    '.join(entry(n) for n in items[j:j+cols]) for j in range(0,6,cols)] + ['  '+paint('m')+'   全部操作']
    if w>=62:
        stride = (w-2)//3
        out = ['  '+''.join(paint(cell(group,stride),'1;36') for group,_ in GROUPS),'']
        for j in range(7):
            if j in (3,6):
                out.append('')
            line = '  '
            for _,ids in GROUPS:
                n=ids[j]
                label=text(n)
                line += entry(n)+cell(label,stride-4)[len(label):]
            out.append(line.rstrip())
        return out
    out = []
    for group,ids in GROUPS:
        out.append('  '+paint(group,'1'))
        for j in range(0,len(ids),2 if w>=36 else 1):
            line = '  '+entry(ids[j])
            if w>=36 and j+1<len(ids):
                label = text(ids[j])
                line += cell(label,w//2-5)[len(label):]+entry(ids[j+1])
            out.append(line)
        out.append('')
    return out


def primary_action(rows):
    if not rows:
        return '添加节点','add'
    if rows[0].get('profile') != PROFILE:
        return '迁移网段','migrate'
    return '导入指引','guide'


def dashboard(rows,w,h,page,expanded):
    compact = (w<62 or h<21) and not expanded
    actions = shortcuts(w,compact,primary_action(rows)[0])
    if expanded and (w<62 or h<21):
        size = max(1,h-4)
        pages = max(1,(len(actions)+size-1)//size)
        page %= pages
        part = actions[page*size:(page+1)*size]
        if pages>1:
            part.append(f'  {page+1}/{pages}  [ 上页  ] 下页')
        return '\n'.join([*part,'  m  返回线路总览']),page
    limit = max(1,(h-len(actions)-10)//(2 if w<42 else 1))
    pages = max(1,(len(rows)+limit-1)//limit)
    page %= pages
    lines = line_view(rows,w,page,limit)
    lines += ['',*actions,'','  '+paint('─'*(w-4),'36')]
    return '\n'.join(lines),page


def draw_dashboard(text,first):
    # A short one-time reveal on interactive SSH terminals. No artificial progress.
    redraw()
    if not first or not terminal() or (os.getenv('TBSX_NO_ANIMATION') or os.getenv('TSUX_NO_ANIMATION')):
        print(text)
        return
    for line in text.splitlines():
        print(line,flush=True)
        time.sleep(.012)


def menu_action(p, pick, rows):
    title,cmd = primary_action(rows) if pick=='1' else ITEMS[pick]
    args = cmd.split()
    heading(f'{pick}  /  {title}')
    if 2 <= int(pick) <= 14:
        need(rows,'请先添加线路。')
        if len(rows)==1:
            selected=rows[0]
        else:
            for r in rows:
                print(f"  {r['id']}   {r['name']}   {r['ports']}")
            value = input('\n  线路 ID [回车返回]：').strip()
            if not value:
                return
            i=ident(value)
            selected = next((r for r in rows if r['id']==i),None)
            need(selected, '未找到此线路。')
        args.append(selected['id'])
        if pick!='2':
            print(f"  {selected['id']}   {selected['name']}   UDP {selected['ports']}\n")
    if pick == '20':
        path = input('  备份路径 [回车返回]：').strip()
        if not path:
            return
        args.append(path)
    risky = {'7':'显示含密码的完整配置？','8':'显示含密码的分享链接？','9':'显示含密码的二维码？',
             '18':'恢复原来的全机 TCP 和默认队列？', '5':'停止这条线路？当前连接将中断。',
             '6':'重启这条线路？当前连接将短暂中断。','16':'修复缺失的防火墙规则？'}
    if pick in risky and not confirm(risky[pick]):
        print('  已取消，未执行操作。')
        return
    if pick=='10':
        print('  按 Ctrl+C 停止查看日志，不会停止线路。\n')
    a=p.parse_args(args)
    a.interactive=True
    execute(a)


def menu(p):
    page, expanded, first = 0,False,True
    with screen():
        while True:
            with working('刷新线路状态'):
                rows = line_rows()
            text,page = dashboard(rows,width(),shutil.get_terminal_size().lines,page,expanded)
            draw_dashboard(text,first)
            first=False
            prompt = '  [回车刷新 · 0 退出]  › ' if width()>=34 else '  [0 退出] › '
            try:
                pick = input('  '+paint('选择')+prompt).strip().lower()
            except (KeyboardInterrupt,EOFError):
                return
            if pick=='0':
                return
            if not pick:
                continue
            if pick in ('[',']'):
                page += 1 if pick==']' else -1
                continue
            if pick=='m':
                expanded = not expanded
                page = 0
                continue
            redraw()
            try:
                need(pick in ITEMS,'请输入菜单中的编号。')
                menu_action(p,pick,rows)
                if pick == '21':
                    return
            except FAILURES as e:
                print(paint('  提示：','33'),e)
            except (KeyboardInterrupt,SystemExit):
                print('\n  已中断。')
            input('\n  按回车返回菜单 … ')


def main():
    p = parser()
    a = p.parse_args()
    need(sys.platform == 'linux' and os.geteuid()==0, '请在 Linux VPS 使用 sudo 或 root 运行')
    os.environ['PATH'] = '/usr/sbin:/usr/bin:/sbin:/bin'
    os.environ['LC_ALL'] = 'C.UTF-8'
    os.umask(0o077)
    if a.cmd == 'install':
        BASE.mkdir(mode=0o700,exist_ok=True)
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
if [ "$#" -eq 1 ] && [ -t 0 ]; then /usr/local/bin/tbsx; fi
# stdin now points at the terminal; never read the next keystrokes as shell code.
exit 0
}
main "$@"
