"""Offline tests for clock diagnostics: never touch system clock, services, or external network."""
import contextlib
from datetime import datetime, timezone
import io
from pathlib import Path
import subprocess
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

import tbsx as t
from test_tbsx import line


def _sample(offset, rtt=0.1, url='https://example.test/'):
    return {'url': url, 'ok': True, 'offset': offset, 'rtt': rtt}


class ClockTests(unittest.TestCase):
    def setUp(self):
        self.stack = contextlib.ExitStack()
        self.addCleanup(self.stack.close)
        self.folder = Path(self.stack.enter_context(tempfile.TemporaryDirectory()))
        self.stack.enter_context(patch.multiple(
            t, BASE=self.folder, LIB=self.folder/'lib', BIN=self.folder/'bin',
            LEGACY_BIN=self.folder/'alias', UNIT=self.folder/'unit',
            INIT_DIR=self.folder/'init.d', OPENRC=False,
            CORE=self.folder/'lib'/t.TARGET_CORE/'tsubasa-tun',
            CORE_VERSION=t.TARGET_CORE,
        ))
        self.out = self.stack.enter_context(contextlib.redirect_stdout(io.StringIO()))
        self.stack.enter_context(patch.object(t, '_service_state', return_value=(False, False)))
        self.stack.enter_context(patch.object(t, '_probe_cmd', return_value=(-1, '', '')))
        self.stack.enter_context(patch.object(t, 'probe_https_clock', side_effect=AssertionError('unexpected network')))
        self.now_ts = datetime(2026, 12, 24, 15, 42, 52, tzinfo=timezone.utc).timestamp()
        self.stack.enter_context(patch.object(t, '_clock_now', return_value=(self.now_ts, 100.0)))

    def test_slow_and_fast_415_seconds(self):
        d = t.as_multi(line())
        t.persist(d)
        before = (self.folder/'01.json').read_bytes()
        for offset, word in [(-415.0, '慢'), (415.0, '快')]:
            samples = [_sample(offset, 0.1, u) for u in t.CLOCK_HTTPS_URLS]
            with patch.object(t, 'probe_https_clock', return_value=(samples, [])):
                rep = t.clock_status()
            self.assertEqual(rep['level'], 'critical')
            self.assertIn(f'本机{word}约 415 秒', rep['offset_text'])
            self.assertIn('tbsx clock fix', rep['advice'])
        self.assertEqual((self.folder/'01.json').read_bytes(), before)

    def test_exact_thresholds_deterministic(self):
        expected = [
            (89.0, 'ok'), (-89.0, 'ok'),
            (90.0, 'warn'), (-90.0, 'warn'),
            (119.0, 'warn'), (-119.0, 'warn'),
            (120.0, 'warn'), (-120.0, 'warn'),
            (121.0, 'critical'), (-121.0, 'critical'),
        ]
        for off, want in expected:
            lvl, _ = t.classify_clock_offset(off, 0.0)
            self.assertEqual(lvl, want, (off, lvl, want))
        # HTTPS uncertainty crossing 90s / 120s boundary:
        # 88.5 +/- 2.0 touches 90s -> warn; 121.0 +/- 2.0 has lo=119 <= 120 -> warn (not critical);
        # 123.0 +/- 2.0 has lo=121 > 120 -> critical.
        self.assertEqual(t.classify_clock_offset(88.5, 2.0)[0], 'warn')
        self.assertEqual(t.classify_clock_offset(121.0, 2.0)[0], 'warn')
        self.assertEqual(t.classify_clock_offset(123.0, 2.0)[0], 'critical')
        # Unknown core version -> unknown.
        self.assertEqual(t.classify_clock_offset(415.0, 0.0, core_version='999.01')[0], 'unknown')

    def test_https_clustering_outlier_single_conflict(self):
        # One outlier among 3 -> excluded, 2 agreed.
        med, unc, cnt, st = t._cluster_https_samples([_sample(-415.0, 0.1), _sample(-414.0, 0.2), _sample(0.0, 0.1)])
        self.assertEqual((st, cnt), ('agreed', 2))
        self.assertAlmostEqual(med, -414.5)
        self.assertGreaterEqual(unc, 1.0)
        # Single source -> low confidence -> unknown.
        with patch.object(t, 'probe_https_clock', return_value=([_sample(-415.0, 0.1)], [('u2', 'timeout'), ('u3', 'tls')])):
            rep = t.assess_clock()
        self.assertEqual(rep['level'], 'unknown')
        self.assertIn('仅 1 个 HTTPS 来源', rep['offset_text'])
        # All 3 conflict -> unknown.
        with patch.object(t, 'probe_https_clock', return_value=([_sample(-415.0), _sample(-100.0), _sample(50.0)], [])):
            rep = t.assess_clock()
        self.assertEqual(rep['level'], 'unknown')
        self.assertIn('冲突', rep['risk_text'])
        # All unreachable + TLS error -> unknown with TLS note.
        with patch.object(t, 'probe_https_clock', return_value=([], [('u1', 'tls'), ('u2', 'timeout'), ('u3', 'net')])):
            rep = t.assess_clock()
        self.assertEqual(rep['level'], 'unknown')
        self.assertTrue(any('TLS' in n for n in rep['notes']))

    def test_https_stuck_dns_respects_total_timeout(self):
        blocker = threading.Event()
        def slow_sample(url, timeout=2.0):
            if 'cloudflare' in url:
                return _sample(-10.0, 0.05, url)
            blocker.wait(10.0)
            return _sample(-10.0, 0.05, url)
        t0 = time.monotonic()
        with patch.object(t, '_https_head_sample', side_effect=slow_sample):
            # Call the real probe_https_clock by unpatching it temporarily.
            pass
        # Directly invoke original function from class/module via reload-free reference:
        orig_probe = t.probe_https_clock
        # Wait: probe_https_clock was patched in setUp; stop that patch to test real timeout.
        self.stack.close()
        with patch.object(t, '_https_head_sample', side_effect=slow_sample):
            t0 = time.monotonic()
            samples, errors = t.probe_https_clock(per_timeout=0.1, total_timeout=0.25)
            elapsed = time.monotonic() - t0
        blocker.set()
        self.assertEqual(len(samples), 1)
        self.assertEqual(len(errors), 2)
        self.assertLess(elapsed, 1.0)

    def test_https_head_rejects_cache_jump_and_handles_gmt(self):
        class FakeResp:
            def __init__(self, status, headers):
                self.status = status
                self._h = headers
            def read(self, n=0):
                return b''
            def getheaders(self):
                return list(self._h.items())

        class FakeConn:
            resp = None
            def __init__(self, *a, **kw):
                pass
            def request(self, *a, **kw):
                pass
            def getresponse(self):
                return FakeConn.resp
            def close(self):
                pass

        # 1. Valid GMT Date, local slow by 415s: remote is 2026-12-24 15:49:47 GMT
        FakeConn.resp = FakeResp(200, {'Date': 'Thu, 24 Dec 2026 15:49:47 GMT'})
        with patch.object(t.http.client, 'HTTPSConnection', FakeConn), \
             patch.object(t, '_clock_now', side_effect=[(self.now_ts, 10.0), (self.now_ts + 0.2, 10.2)]):
            res = t._https_head_sample('https://www.cloudflare.com/')
        self.assertTrue(res['ok'])
        self.assertAlmostEqual(res['offset'], -414.9, places=1)

        # 2. Cached Age > 2s -> rejected
        FakeConn.resp = FakeResp(200, {'Date': 'Thu, 24 Dec 2026 15:49:47 GMT', 'Age': '30'})
        with patch.object(t.http.client, 'HTTPSConnection', FakeConn), \
             patch.object(t, '_clock_now', side_effect=[(self.now_ts, 10.0), (self.now_ts + 0.1, 10.1)]):
            res = t._https_head_sample('https://www.cloudflare.com/')
        self.assertFalse(res['ok'])
        self.assertEqual(res['reason'], 'cached')

        # 3. Wall clock jumped during request -> rejected
        FakeConn.resp = FakeResp(200, {'Date': 'Thu, 24 Dec 2026 15:49:47 GMT'})
        with patch.object(t.http.client, 'HTTPSConnection', FakeConn), \
             patch.object(t, '_clock_now', side_effect=[(self.now_ts, 10.0), (self.now_ts + 100.1, 10.1)]):
            res = t._https_head_sample('https://www.cloudflare.com/')
        self.assertFalse(res['ok'])
        self.assertEqual(res['reason'], 'jump')

        # 4. Redirect 301 -> rejected
        FakeConn.resp = FakeResp(301, {'Date': 'Thu, 24 Dec 2026 15:49:47 GMT', 'Location': 'https://evil.test/'})
        with patch.object(t.http.client, 'HTTPSConnection', FakeConn), \
             patch.object(t, '_clock_now', side_effect=[(self.now_ts, 10.0), (self.now_ts + 0.1, 10.1)]):
            res = t._https_head_sample('https://www.cloudflare.com/')
        self.assertFalse(res['ok'])
        self.assertEqual(res['reason'], 'http-301')

    def test_chrony_local_evidence_and_no_source(self):
        tracking_ok = """Reference ID    : A29FC801 (162.159.200.1)
Stratum         : 4
Ref time (UTC)  : Thu Dec 24 15:40:00 2026
System time     : 0.000123456 seconds slow of NTP time
Last offset     : +0.500000000 seconds
Leap status     : Normal
"""
        sources_ok = """MS Name/IP address         Stratum Poll Reach LastRx Last sample
===============================================================================
^* 162.159.200.1                 3   6   377    12   -123us[ -123us] +/-   10ms
"""
        sources_none = """MS Name/IP address         Stratum Poll Reach LastRx Last sample
===============================================================================
^? 162.159.200.1                 0   6     0     -     +0ns[   +0ns] +/-    0ns
"""
        # Valid chrony -> uses System time (not Last offset), does NOT call HTTPS.
        def probe(*args, **kw):
            if args[:3] == ('chronyc', '-n', 'tracking'):
                return (0, tracking_ok, '')
            if args[:3] == ('chronyc', '-n', 'sources'):
                return (0, sources_ok, '')
            return (-1, '', '')
        with patch.object(t.shutil, 'which', side_effect=lambda c: '/usr/bin/chronyc' if c == 'chronyc' else None), \
             patch.object(t, '_service_state', side_effect=lambda s: (True, True) if s == 'chronyd' else (False, False)), \
             patch.object(t, '_probe_cmd', side_effect=probe):
            rep = t.assess_clock(offline=False)
        self.assertEqual(rep['level'], 'ok')
        self.assertAlmostEqual(rep['offset'], -0.000123456, places=6)

        # Service running but no selected source -> does NOT claim ok from service state alone.
        def probe_nosrc(*args, **kw):
            if args[:3] == ('chronyc', '-n', 'tracking'):
                return (0, tracking_ok, '')
            if args[:3] == ('chronyc', '-n', 'sources'):
                return (0, sources_none, '')
            return (-1, '', '')
        with patch.object(t.shutil, 'which', side_effect=lambda c: '/usr/bin/chronyc' if c == 'chronyc' else None), \
             patch.object(t, '_service_state', side_effect=lambda s: (True, True) if s == 'chronyd' else (False, False)), \
             patch.object(t, '_probe_cmd', side_effect=probe_nosrc):
            rep = t.assess_clock(offline=True)
        self.assertEqual(rep['level'], 'unknown')
        self.assertTrue(any('尚未选中' in n for n in rep['notes']))

    def test_no_service_but_accurate_clock_adds_maintenance_tip(self):
        samples = [_sample(0.2, 0.1, u) for u in t.CLOCK_HTTPS_URLS]
        with patch.object(t, 'probe_https_clock', return_value=(samples, [])):
            rep = t.assess_clock()
        self.assertEqual(rep['level'], 'ok')
        self.assertIn('缺少持续时间同步服务', rep['advice'])

    def test_timedatectl_boolean_only_does_not_fabricate_zero(self):
        def probe(*args, **kw):
            if args[:2] == ('timedatectl', 'show'):
                return (0, 'NTP=yes\nNTPSynchronized=yes\n', '')
            if args[:2] == ('timedatectl', 'timesync-status'):
                return (1, '', 'not available')
            return (-1, '', '')
        with patch.object(t.shutil, 'which', side_effect=lambda c: '/usr/bin/timedatectl' if c == 'timedatectl' else None), \
             patch.object(t, '_service_state', side_effect=lambda s: (True, True) if s == 'systemd-timesyncd' else (False, False)), \
             patch.object(t, '_probe_cmd', side_effect=probe):
            rep = t.assess_clock(offline=True)
        self.assertEqual(rep['level'], 'unknown')
        self.assertIsNone(rep['offset'])

    def test_clock_status_runs_without_install_or_tun_and_offline_never_probes(self):
        # No installed.json, OpenRC=True, no chronyc/timedatectl
        with patch.object(t, 'OPENRC', True), patch.object(t.shutil, 'which', return_value=None):
            args = t.parser().parse_args(['clock', 'status', '--offline'])
            rep = t.dispatch(args)
        self.assertEqual(rep['level'], 'unknown')
        self.assertIn('离线模式', rep['offset_text'])

    def test_doctor_preflight_failure_still_shows_clock_and_keeps_exit_error(self):
        t.write_json(self.folder/'installed.json', {'version': t.VERSION, 'core': t.CORE_VERSION})
        with patch.object(t, 'preflight', side_effect=t.Error('需要 /dev/net/tun')):
            args = t.parser().parse_args(['doctor', '--offline'])
            with self.assertRaisesRegex(t.Error, '/dev/net/tun'):
                t.dispatch(args)
        self.assertIn('基础预检未通过', self.out.getvalue())
        self.assertIn('系统时间', self.out.getvalue())

    def test_doctor_strict_clock_raises_on_critical_but_default_does_not(self):
        t.write_json(self.folder/'installed.json', {'version': t.VERSION, 'core': t.CORE_VERSION})
        samples = [_sample(-415.0, 0.1, u) for u in t.CLOCK_HTTPS_URLS]
        with patch.object(t, 'preflight'), patch.object(t, 'output', return_value='tsubasa-tun 310.34'), \
             patch.object(t, 'wan', return_value='eth0'), patch.object(t, 'bbr'), \
             patch.object(t, 'firewall'), patch.object(t, 'probe_https_clock', return_value=(samples, [])):
            t.dispatch(t.parser().parse_args(['doctor']))
            self.assertIn('本机慢约 415 秒', self.out.getvalue())
            with self.assertRaisesRegex(t.Error, '严格检查'):
                t.dispatch(t.parser().parse_args(['doctor', '--strict-clock']))

    def test_local_vs_https_conflict_and_timezone_independence(self):
        # Local chrony says 0s, but external HTTPS says -415s (when force_external=True) -> conflict
        with patch.object(t, 'collect_local_clock', return_value={
            'installed': ['chronyd'], 'running': ['chronyd'], 'synced': True,
            'offset': 0.01, 'uncertainty': 0.5, 'source': 'chrony', 'notes': [],
        }), patch.object(t, 'probe_https_clock', return_value=([_sample(-415.0), _sample(-414.5)], [])):
            rep = t.assess_clock(offline=False, force_external=True)
        self.assertEqual(rep['level'], 'unknown')
        self.assertIn('冲突', rep['risk_text'])

        # Timezone / DST display does not alter UTC timestamp or offset calculation.
        with patch.object(t, '_clock_tz_name', return_value='PDT (UTC-07:00)'), \
             patch.object(t, 'probe_https_clock', return_value=([_sample(-415.0), _sample(-415.0)], [])):
            rep = t.assess_clock()
        self.assertEqual(rep['utc'], '2026-12-24 15:42:52 UTC')
        self.assertEqual(rep['tz'], 'PDT (UTC-07:00)')
        self.assertEqual(rep['level'], 'critical')

    def test_ntpq_and_timesync_status_parsers(self):
        ntpq_out = """     remote           refid      st t when poll reach   delay   offset  jitter
==============================================================================
*162.159.200.1   10.1.2.3         3 u   12   64  377   12.345  +415000.0   1.234
"""
        peer = t._parse_ntpq_peers(ntpq_out)
        self.assertIsNotNone(peer)
        self.assertAlmostEqual(peer['offset'], -415.0, places=1)
        self.assertAlmostEqual(t._parse_timesync_status('Offset: +415.0s\n'), -415.0, places=1)
        self.assertAlmostEqual(t._parse_timesync_status('Offset: -50ms\n'), 0.05, places=3)

    def test_clock_fix_declined_or_noninteractive_never_writes(self):
        samples = [_sample(-415.0, 0.1, u) for u in t.CLOCK_HTTPS_URLS]
        with patch.object(t, 'probe_https_clock', return_value=(samples, [])), \
             patch.object(t, '_os_id', return_value='debian'), \
             patch.object(t.shutil, 'which', side_effect=lambda c: f'/usr/bin/{c}' if c in ('apt-get', 'systemctl') else None), \
             patch.object(t, '_apt_plan_removes', return_value=[]), \
             patch.object(t, 'run', side_effect=AssertionError('should not run')) as run_mock, \
             patch.object(t, 'interactive_tty', return_value=False):
            self.assertFalse(t.clock_fix(yes=False))
            run_mock.assert_not_called()
        self.assertIn('非交互环境缺少 --yes', self.out.getvalue())

        with patch.object(t, 'probe_https_clock', return_value=(samples, [])), \
             patch.object(t, '_os_id', return_value='debian'), \
             patch.object(t.shutil, 'which', side_effect=lambda c: f'/usr/bin/{c}' if c in ('apt-get', 'systemctl') else None), \
             patch.object(t, '_apt_plan_removes', return_value=[]), \
             patch.object(t, 'run', side_effect=AssertionError('should not run')), \
             patch.object(t, 'interactive_tty', return_value=True), \
             patch.object(t, 'confirm', return_value=False):
            self.assertFalse(t.clock_fix(yes=False))
        self.assertIn('已取消', self.out.getvalue())

    def test_clock_fix_noop_when_synced_and_refuses_other_ntp(self):
        with patch.object(t, 'collect_local_clock', return_value={
            'installed': ['chronyd'], 'running': ['chronyd'], 'synced': True,
            'offset': -0.02, 'uncertainty': 0.5, 'source': 'chrony', 'notes': [],
        }), patch.object(t, 'run', side_effect=AssertionError('no-op')):
            self.assertFalse(t.clock_fix(yes=True))
        self.assertIn('无需修改', self.out.getvalue())

        with patch.object(t, 'collect_local_clock', return_value={
            'installed': ['ntpd'], 'running': ['ntpd'], 'synced': False,
            'offset': None, 'uncertainty': 0.0, 'source': '', 'notes': [],
        }), patch.object(t, 'probe_https_clock', return_value=([_sample(-415.0), _sample(-415.0)], [])), \
             patch.object(t, 'run', side_effect=AssertionError('must not install second ntp')):
            self.assertFalse(t.clock_fix(yes=True))
        self.assertIn('检测到已有时间服务：ntpd', self.out.getvalue())

    def test_clock_fix_debian_install_chrony_and_keep_node_untouched(self):
        d = t.as_multi(line())
        t.persist(d)
        node_before = (self.folder/'01.json').read_bytes()
        conf = self.folder/'chrony.conf'
        conf.write_text('confdir /etc/chrony/conf.d\n', encoding='utf8')
        snippet = self.folder/'conf.d'/'99-tsubasa-x-client.conf'
        samples = [_sample(-415.0, 0.1, u) for u in t.CLOCK_HTTPS_URLS]
        cmds = []
        def fake_run(*args, **kw):
            cmds.append(args)
            return subprocess.CompletedProcess(args, 0, '', '')
        def fake_probe(*args, **kw):
            cmds.append(args)
            if args[:2] == ('chronyc', 'makestep'):
                return (0, '200 OK\n', '')
            if args[:2] == ('chronyc', 'waitsync'):
                return (0, 'try: 1, synced: 1\n', '')
            return (-1, '', '')
        after_ok = {
            'utc': '2026-12-24 15:49:47 UTC', 'tz': 'UTC', 'sync_text': '运行中：chrony · 已同步',
            'offset': -0.01, 'uncertainty': 0.5, 'offset_text': '偏差小于 1 秒（chrony）',
            'confidence': 'high', 'level': 'ok', 'risk_text': '正常', 'advice': '无需调整',
            'notes': [], 'local': {'installed': ['chrony'], 'running': ['chrony'], 'synced': True},
            'offline': True,
        }
        orig_assess = t.assess_clock
        calls = {'n': 0}
        def fake_assess(**kw):
            calls['n'] += 1
            return orig_assess(**kw) if calls['n'] == 1 else after_ok
        with patch.multiple(t, CHRONY_CONF=conf, CHRONY_SNIPPET=snippet), \
             patch.object(t, '_os_id', return_value='debian'), \
             patch.object(t.shutil, 'which', side_effect=lambda c: f'/usr/bin/{c}' if c in ('apt-get', 'systemctl') else None), \
             patch.object(t, '_apt_plan_removes', return_value=[]), \
             patch.object(t, 'probe_https_clock', return_value=(samples, [])), \
             patch.object(t, 'run', side_effect=fake_run), \
             patch.object(t, '_probe_cmd', side_effect=fake_probe), \
             patch.object(t, '_wait_chrony_source', return_value=({'offset': -415.0, 'usable': True}, {'selected': ['162.159.200.1']})), \
             patch.object(t, 'assess_clock', side_effect=fake_assess):
            self.assertTrue(t.clock_fix(yes=True))
        self.assertTrue(snippet.is_file())
        self.assertIn('port 0', snippet.read_text(encoding='utf8'))
        self.assertTrue(any(c[:2] == ('chronyc', 'makestep') for c in cmds))
        self.assertTrue(any(c[:2] == ('chronyc', 'waitsync') for c in cmds))
        self.assertFalse(any('tsubasa-x' in ' '.join(map(str, c)) for c in cmds))
        self.assertEqual((self.folder/'01.json').read_bytes(), node_before)

    def test_clock_fix_failures_and_alpine_guard(self):
        samples = [_sample(-415.0, 0.1, u) for u in t.CLOCK_HTTPS_URLS]
        # 1. apt-get -s would remove a package -> abort
        with patch.object(t, '_os_id', return_value='ubuntu'), \
             patch.object(t.shutil, 'which', side_effect=lambda c: f'/usr/bin/{c}' if c in ('apt-get', 'systemctl') else None), \
             patch.object(t, 'probe_https_clock', return_value=(samples, [])), \
             patch.object(t, '_apt_plan_removes', return_value=['systemd-timesyncd']):
            with self.assertRaisesRegex(t.Error, '卸载现有软件包'):
                t.clock_fix(yes=True)

        # 2. No valid time source after start -> raises, no makestep
        with patch.object(t, 'collect_local_clock', return_value={
            'installed': ['chronyd'], 'running': ['chronyd'], 'synced': False,
            'offset': None, 'uncertainty': 0.0, 'source': '', 'notes': [],
        }), patch.object(t, 'probe_https_clock', return_value=(samples, [])), \
             patch.object(t, '_wait_chrony_source', return_value=(None, None)), \
             patch.object(t, '_probe_cmd', side_effect=AssertionError('must not makestep')):
            with self.assertRaisesRegex(t.Error, '未选中有效外部时间源'):
                t.clock_fix(yes=True)

        # 3. Alpine / OpenRC never calls apt or systemctl
        with patch.object(t, 'OPENRC', True), \
             patch.object(t, '_os_id', return_value='alpine'), \
             patch.object(t, 'probe_https_clock', return_value=(samples, [])), \
             patch.object(t, 'run', side_effect=AssertionError('must not call apt/systemctl')):
            self.assertFalse(t.clock_fix(yes=True))
        self.assertIn('apk add chrony', self.out.getvalue())

    def test_clock_fix_declined_or_noninteractive_never_writes(self):
        samples = [_sample(-415.0, 0.1, u) for u in t.CLOCK_HTTPS_URLS]
        with patch.object(t, 'probe_https_clock', return_value=(samples, [])), \
             patch.object(t, '_os_id', return_value='debian'), \
             patch.object(t.shutil, 'which', side_effect=lambda c: f'/usr/bin/{c}' if c in ('apt-get', 'systemctl') else None), \
             patch.object(t, '_apt_plan_removes', return_value=[]), \
             patch.object(t, 'run', side_effect=AssertionError('should not run')) as run_mock, \
             patch.object(t, 'interactive_tty', return_value=False):
            self.assertFalse(t.clock_fix(yes=False))
            run_mock.assert_not_called()
        self.assertIn('非交互环境缺少 --yes', self.out.getvalue())

        with patch.object(t, 'probe_https_clock', return_value=(samples, [])), \
             patch.object(t, '_os_id', return_value='debian'), \
             patch.object(t.shutil, 'which', side_effect=lambda c: f'/usr/bin/{c}' if c in ('apt-get', 'systemctl') else None), \
             patch.object(t, '_apt_plan_removes', return_value=[]), \
             patch.object(t, 'run', side_effect=AssertionError('should not run')), \
             patch.object(t, 'interactive_tty', return_value=True), \
             patch.object(t, 'confirm', return_value=False):
            self.assertFalse(t.clock_fix(yes=False))
        self.assertIn('已取消', self.out.getvalue())

    def test_clock_fix_noop_when_synced_and_refuses_other_ntp(self):
        with patch.object(t, 'collect_local_clock', return_value={
            'installed': ['chronyd'], 'running': ['chronyd'], 'synced': True,
            'offset': -0.02, 'uncertainty': 0.5, 'source': 'chrony', 'notes': [],
        }), patch.object(t, 'run', side_effect=AssertionError('no-op')):
            self.assertFalse(t.clock_fix(yes=True))
        self.assertIn('无需修改', self.out.getvalue())

        with patch.object(t, 'collect_local_clock', return_value={
            'installed': ['ntpd'], 'running': ['ntpd'], 'synced': False,
            'offset': None, 'uncertainty': 0.0, 'source': '', 'notes': [],
        }), patch.object(t, 'probe_https_clock', return_value=([_sample(-415.0), _sample(-415.0)], [])), \
             patch.object(t, 'run', side_effect=AssertionError('must not install second ntp')):
            self.assertFalse(t.clock_fix(yes=True))
        self.assertIn('检测到已有时间服务：ntpd', self.out.getvalue())

    def test_clock_fix_debian_install_chrony_and_keep_node_untouched(self):
        d = t.as_multi(line())
        t.persist(d)
        node_before = (self.folder/'01.json').read_bytes()
        conf = self.folder/'chrony.conf'
        conf.write_text('confdir /etc/chrony/conf.d\n', encoding='utf8')
        snippet = self.folder/'conf.d'/'99-tsubasa-x-client.conf'
        samples = [_sample(-415.0, 0.1, u) for u in t.CLOCK_HTTPS_URLS]
        cmds = []
        def fake_run(*args, **kw):
            cmds.append(args)
            return subprocess.CompletedProcess(args, 0, '', '')
        def fake_probe(*args, **kw):
            cmds.append(args)
            if args[:2] == ('chronyc', 'makestep'):
                return (0, '200 OK\n', '')
            if args[:2] == ('chronyc', 'waitsync'):
                return (0, 'try: 1, synced: 1\n', '')
            return (-1, '', '')
        after_ok = {
            'utc': '2026-12-24 15:49:47 UTC', 'tz': 'UTC', 'sync_text': '运行中：chrony · 已同步',
            'offset': -0.01, 'uncertainty': 0.5, 'offset_text': '偏差小于 1 秒（chrony）',
            'confidence': 'high', 'level': 'ok', 'risk_text': '正常', 'advice': '无需调整',
            'notes': [], 'local': {'installed': ['chrony'], 'running': ['chrony'], 'synced': True},
            'offline': True,
        }
        orig_assess = t.assess_clock
        calls = {'n': 0}
        def fake_assess(**kw):
            calls['n'] += 1
            return orig_assess(**kw) if calls['n'] == 1 else after_ok
        with patch.multiple(t, CHRONY_CONF=conf, CHRONY_SNIPPET=snippet), \
             patch.object(t, '_os_id', return_value='debian'), \
             patch.object(t.shutil, 'which', side_effect=lambda c: f'/usr/bin/{c}' if c in ('apt-get', 'systemctl') else None), \
             patch.object(t, '_apt_plan_removes', return_value=[]), \
             patch.object(t, 'probe_https_clock', return_value=(samples, [])), \
             patch.object(t, 'run', side_effect=fake_run), \
             patch.object(t, '_probe_cmd', side_effect=fake_probe), \
             patch.object(t, '_wait_chrony_source', return_value=({'offset': -415.0, 'usable': True}, {'selected': ['162.159.200.1']})), \
             patch.object(t, 'assess_clock', side_effect=fake_assess):
            self.assertTrue(t.clock_fix(yes=True))
        self.assertTrue(snippet.is_file())
        self.assertIn('port 0', snippet.read_text(encoding='utf8'))
        self.assertTrue(any(c[:2] == ('chronyc', 'makestep') for c in cmds))
        self.assertTrue(any(c[:2] == ('chronyc', 'waitsync') for c in cmds))
        self.assertFalse(any('tsubasa-x' in ' '.join(map(str, c)) for c in cmds))
        self.assertEqual((self.folder/'01.json').read_bytes(), node_before)

    def test_clock_fix_failures_and_alpine_guard(self):
        samples = [_sample(-415.0, 0.1, u) for u in t.CLOCK_HTTPS_URLS]
        # 1. apt-get -s would remove a package -> abort
        with patch.object(t, '_os_id', return_value='ubuntu'), \
             patch.object(t.shutil, 'which', side_effect=lambda c: f'/usr/bin/{c}' if c in ('apt-get', 'systemctl') else None), \
             patch.object(t, 'probe_https_clock', return_value=(samples, [])), \
             patch.object(t, '_apt_plan_removes', return_value=['systemd-timesyncd']):
            with self.assertRaisesRegex(t.Error, '卸载现有软件包'):
                t.clock_fix(yes=True)

        # 2. No valid time source after start -> raises, no makestep
        with patch.object(t, 'collect_local_clock', return_value={
            'installed': ['chronyd'], 'running': ['chronyd'], 'synced': False,
            'offset': None, 'uncertainty': 0.0, 'source': '', 'notes': [],
        }), patch.object(t, 'probe_https_clock', return_value=(samples, [])), \
             patch.object(t, '_wait_chrony_source', return_value=(None, None)), \
             patch.object(t, '_probe_cmd', side_effect=AssertionError('must not makestep')):
            with self.assertRaisesRegex(t.Error, '未选中有效外部时间源'):
                t.clock_fix(yes=True)

        # 3. Alpine / OpenRC never calls apt or systemctl
        with patch.object(t, 'OPENRC', True), \
             patch.object(t, '_os_id', return_value='alpine'), \
             patch.object(t, 'probe_https_clock', return_value=(samples, [])), \
             patch.object(t, 'run', side_effect=AssertionError('must not call apt/systemctl')):
            self.assertFalse(t.clock_fix(yes=True))
        self.assertIn('apk add chrony', self.out.getvalue())
