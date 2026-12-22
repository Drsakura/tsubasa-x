"""Build a readable, self-contained installer; no network or pip required."""
import hashlib
from pathlib import Path
import zipfile

ROOT = Path(__file__).resolve().parent
HEADER = '''#!/usr/bin/env bash
# Tsubasa-X | generated from build.py and tsux.py. No remote script loading.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
umask 077
main() {
if [[ ${1:-} == --help ]]; then
    echo 'sudo bash install.sh [--host HOST] [--name NAME] [--port 15300-15307] [--bbr] [--install-only] [--archive PATH] [--accept-rc]'
    echo '交互式安装 Tsubasa-X 测试版。--accept-rc 表示明确同意安装候选版。'
    exit 0
fi
[[ $(uname -s) == Linux && $EUID == 0 ]] || { echo '请在 Linux 测试 VPS 使用 sudo bash install.sh' >&2; exit 1; }
[[ -d /run/systemd/system && -c /dev/net/tun ]] || { echo '需要 systemd 和 /dev/net/tun。' >&2; exit 1; }
if [[ ! -t 0 && -r /dev/tty ]] && ( : </dev/tty ) 2>/dev/null; then exec </dev/tty; fi
missing=0
for cmd in ss ip iptables sysctl; do command -v "$cmd" >/dev/null || missing=1; done
if [[ ! -x /usr/bin/python3 || $missing == 1 || ! -s /etc/ssl/certs/ca-certificates.crt ]]; then
    echo '需要 python3、iproute2、iptables、procps 和 ca-certificates。'
    command -v apt-get >/dev/null || { echo '请先手动安装依赖。'; exit 1; }
    read -r -p '通过 apt 安装缺失的依赖？[y/N] ' answer || exit 1
    [[ $answer == y || $answer == Y ]] || exit 1
    apt-get update
    apt-get install --no-install-recommends -y python3 iproute2 iptables procps ca-certificates
fi
/usr/bin/python3 -I -c 'import sys; sys.exit(0 if sys.version_info >= (3,10) else "需要 Python 3.10 或更高版本")'
work=$(mktemp -d /tmp/tsubasa-x.XXXXXXXXXX)
trap 'rm -f -- "$work/tsux.py"; rmdir -- "$work"' EXIT
cat > "$work/tsux.py" <<'TSUX_PY_END'
'''
FOOTER = '''TSUX_PY_END
/usr/bin/python3 -I -B "$work/tsux.py" install "$@"
}
main "$@"
'''


def build():
    source = (ROOT/'tsux.py').read_text(encoding='utf8').rstrip()+'\n'
    assert '\nTSUX_PY_END\n' not in source
    data = (HEADER + source + FOOTER).encode()
    (ROOT/'install.sh').write_bytes(data)
    (ROOT/'install.sh').chmod(0o755)
    print('install.sh SHA256:',hashlib.sha256(data).hexdigest())
    with zipfile.ZipFile(ROOT/'tsubasa-x-rc.zip','w',zipfile.ZIP_DEFLATED) as bundle:
        for name in ('install.sh','tsux.py','build.py','test_tsux.py','README.md','CHECKLIST.md','.gitattributes','.gitignore'):
            bundle.write(ROOT/name, 'tsubasa-x/'+name)


if __name__ == '__main__':
    build()
