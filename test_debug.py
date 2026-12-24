"""Offline tests for tbsx debug: no real capture, no service restart, strict sanitization."""
import contextlib
import io
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import tbsx as t
from test_tbsx import line


class DebugTests(unittest.TestCase):
    def setUp(self):
        self.stack = contextlib.ExitStack()
        self.addCleanup(self.stack.close)
        self.folder = Path(self.stack.enter_context(tempfile.TemporaryDirectory()))
        self.stack.enter_context(patch.multiple(
            t, BASE=self.folder, LIB=self.folder/'lib', BIN=self.folder/'bin',
            LEGACY_BIN=self.folder/'alias', UNIT=self.folder/'unit',
            INIT_DIR=self.folder/'init.d', LOG_DIR=self.folder/'logs', OPENRC=False,
            CORE=self.folder/'lib'/t.TARGET_CORE/'tsubasa-tun',
            CORE_VERSION=t.TARGET_CORE,
        ))
        self.out = self.stack.enter_context(contextlib.redirect_stdout(io.StringIO()))
        self.d = t.as_multi(line())
        self.d['devices'][0]['name'] = '张三的电脑'
        t.persist(self.d)
        t.write_json(self.folder/'installed.json', {'version': t.VERSION, 'core': t.CORE_VERSION})
        self.clock_ok = {
            'utc': '2026-12-24 15:42:52 UTC', 'tz': 'UTC', 'sync_text': '运行中：chrony · 已同步',
            'offset': 0.01, 'uncertainty': 0.5, 'offset_text': '偏差小于 1 秒（chrony）',
            'confidence': 'high', 'level': 'ok', 'risk_text': '正常', 'advice': '无需调整',
            'notes': [], 'local': {'installed': ['chrony'], 'running': ['chrony'], 'synced': True},
            'offline': True,
        }
        self.stack.enter_context(patch.object(t, 'assess_clock', return_value=self.clock_ok))
        self.stack.enter_context(patch.object(t, 'output', return_value='tsubasa-tun 310.34 (wire protocol 2)'))
        self.stack.enter_context(patch.object(t, 'state_of', return_value='active'))
        self.stack.enter_context(patch.object(t, 'occupied', return_value={}))
        self.stack.enter_context(patch.object(t, 'main_pid', return_value='1234'))
        self.stack.enter_context(patch.object(t, '_read_iface_stats', return_value=None))
        self.stack.enter_context(patch.object(t, '_read_fw_input_counter', return_value=None))
        self.stack.enter_context(patch.object(t, '_probe_cmd', return_value=(-1, '', '')))

    def test_debug_seconds_bounds(self):
        with self.assertRaisesRegex(t.Error, '5 至 300 秒'):
            t.debug_node(self.d, seconds=4)
        with self.assertRaisesRegex(t.Error, '5 至 300 秒'):
            t.debug_node(self.d, seconds=301)

    def test_debug_bidirectional_traffic_and_sanitization(self):
        secret_key = self.d['devices'][0]['key']
        raw_log = (
            f"tsubasa-tun: handshake failed from 203.0.113.55:44321 for 张三的电脑 "
            f"tsubasa://{secret_key}@hk.example.org:15300#node password=supersecret\n"
            f"unrelated noise line with 198.51.100.1\n"
        )
        snaps = [
            {'pid': '1234', 'users': {}, 'sessions': 0, 'up': 100, 'down': 200, 'iface': None, 'fw': {'packets': 10, 'bytes': 1000}},
            {'pid': '1234', 'users': {}, 'sessions': 1, 'up': 1500, 'down': 3200, 'iface': None, 'fw': {'packets': 25, 'bytes': 4000}},
        ]
        with patch.object(t, '_snapshot_debug', side_effect=snaps), \
             patch.object(t, '_probe_cmd', return_value=(0, raw_log, '')), \
             patch.object(t.time, 'sleep', side_effect=KeyboardInterrupt):
            res = t.debug_node(self.d, seconds=10, offline=True, interactive=True)
        self.assertEqual(res['verdict'], '双向业务流量增长')
        self.assertTrue(res['interrupted'])
        text = self.out.getvalue()
        self.assertNotIn(secret_key, text)
        self.assertNotIn('203.0.113.55', text)
        self.assertNotIn('hk.example.org', text)
        self.assertNotIn('张三的电脑', text)
        self.assertNotIn('supersecret', text)
        self.assertNotIn('198.51.100.1', text)
        self.assertIn('已由 Ctrl+C 提前结束', text)

    def test_debug_counter_reset_and_pid_restart(self):
        # Counter reset
        s1 = {'pid': '1234', 'users': {}, 'sessions': 0, 'up': 500, 'down': 500, 'iface': None, 'fw': None}
        s2 = {'pid': '1234', 'users': {}, 'sessions': 0, 'up': 10, 'down': 10, 'iface': None, 'fw': None}
        self.assertIn('重置', t._classify_debug_observation(s1, s2, None))
        # Process restart
        s3 = {'pid': '5678', 'users': {}, 'sessions': 1, 'up': 10, 'down': 10, 'iface': None, 'fw': None}
        self.assertIn('重启', t._classify_debug_observation(s1, s3, None))
        # Control unavailable + no capture + fw 0 -> 未见入站
        s4 = {'pid': '1234', 'users': None, 'sessions': None, 'up': None, 'down': None, 'iface': None, 'fw': {'packets': 5, 'bytes': 500}}
        s5 = {'pid': '1234', 'users': None, 'sessions': None, 'up': None, 'down': None, 'iface': None, 'fw': {'packets': 5, 'bytes': 500}}
        self.assertIn('观察期未见入站', t._classify_debug_observation(s4, s5, None))
        # Capture verdicts
        self.assertEqual(t._classify_debug_observation(s4, s5, {'available': True, 'inbound': 0, 'outbound': 0}), '观察期未见入站')
        self.assertEqual(t._classify_debug_observation(s4, s5, {'available': True, 'inbound': 5, 'outbound': 0}), '有入站未见出站')
        self.assertEqual(t._classify_debug_observation(s4, s5, {'available': True, 'inbound': 5, 'outbound': 4}), '双向 UDP 但未观察到会话')

    def test_capture_terminates_child_on_timeout_and_interrupt(self):
        class FakeProc:
            def __init__(self):
                self.stdout = io.StringIO('12:00:00 IP 203.0.113.1.50000 > 198.51.100.2.15300: UDP\n'
                                          '12:00:00 IP 198.51.100.2.15300 > 203.0.113.1.50000: UDP\n')
                self.terminated = False
                self.waited = False
            def poll(self):
                return None
            def terminate(self):
                self.terminated = True
            def kill(self):
                self.terminated = True
            def wait(self, timeout=None):
                self.waited = True
                return 0

        proc = FakeProc()
        with patch.object(t.shutil, 'which', return_value='/usr/sbin/tcpdump'), \
             patch.object(t.subprocess, 'Popen', return_value=proc), \
             patch.object(t.time, 'sleep', side_effect=KeyboardInterrupt):
            res = t._capture_udp_summary('eth0', range(15300, 15304), 10)
        self.assertTrue(proc.terminated)
        self.assertTrue(proc.waited)
        self.assertTrue(res['available'])
        self.assertTrue(res['interrupted'])
        self.assertEqual((res['inbound'], res['outbound']), (1, 1))

    def test_debug_does_not_hold_manager_lock(self):
        with patch.object(t, 'lock', side_effect=AssertionError('debug must not hold manager lock')), \
             patch.object(t, '_snapshot_debug', return_value={'pid': '1234', 'users': None, 'sessions': None, 'up': None, 'down': None, 'iface': None, 'fw': None}), \
             patch.object(t.time, 'sleep', side_effect=KeyboardInterrupt):
            args = t.parser().parse_args(['debug', '--seconds', '5', '--offline'])
            t.execute(args)
