"""Build a readable, self-contained installer; no network or pip required."""
import hashlib
from pathlib import Path
import zipfile

ROOT = Path(__file__).resolve().parent
HEADER = '''#!/bin/sh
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
printf '\\n  Tsubasa-X    %s / %s    测试版\\n\\n' "$init" "$(uname -m)"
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
'''
FOOTER = '''TBSX_PY_END
/usr/bin/python3 -I -B "$work/tbsx.py" "$@"
if [ "$open_menu" = yes ]; then /usr/local/bin/tbsx; fi
# stdin now points at the terminal; never read the next keystrokes as shell code.
exit 0
}
main "$@"
'''


def build():
    source = (ROOT/'tbsx.py').read_text(encoding='utf8').rstrip()+'\n'
    assert '\nTBSX_PY_END\n' not in source
    data = (HEADER + source + FOOTER).encode()
    (ROOT/'install.sh').write_bytes(data)
    (ROOT/'install.sh').chmod(0o755)
    print('install.sh SHA256:',hashlib.sha256(data).hexdigest())
    import re
    version = re.search(r"^VERSION = '([0-9a-z.-]+)'$",source,re.M)[1]
    archive = ROOT/f'tsubasa-x-{version}.zip'
    with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED) as bundle:
        for name in ('install.sh','tbsx.py','build.py','test_tbsx.py','test_devices.py','test_updates.py','test_menu.py','test_clock.py','test_debug.py','README.md','CHECKLIST.md','docs/import.png','.gitattributes','.gitignore'):
            bundle.write(ROOT/name, 'tsubasa-x/'+name)
        bundle.writestr('tsubasa-x/SHA256SUMS', ''.join(
            hashlib.sha256((ROOT/name).read_bytes()).hexdigest()+'  '+name+'\n'
            for name in ('install.sh','tbsx.py')))
    print(archive.name,'SHA256:',hashlib.sha256(archive.read_bytes()).hexdigest())


if __name__ == '__main__':
    build()
