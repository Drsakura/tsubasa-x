"""Offline tests: never contact GitHub or change an installed manager."""
import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from urllib.request import Request

import tbsx as t


SCRIPT = b"#!/usr/bin/python3 -I\n# Tsubasa-X managed CLI\nVERSION = '0.2.0-beta.10'\n"
URL = 'https://github.com/Drsakura/tsubasa-x/releases/download/v0.2.0-beta.10/tbsx.py'


def release(script=SCRIPT):
    return {'tag_name':'v0.2.0-beta.10', 'draft':False, 'prerelease':True, 'body':'新版\x1b[2J说明',
            'assets':[{'name':'tbsx.py', 'size':len(script), 'browser_download_url':URL,
                       'state':'uploaded', 'digest':'sha256:'+hashlib.sha256(script).hexdigest()}]}


class UpdateTests(unittest.TestCase):
    def setUp(self):
        stack = contextlib.ExitStack()
        self.addCleanup(stack.close)
        self.folder = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        stack.enter_context(patch.multiple(t, BASE=self.folder, VERSION='0.2.0-beta.2', CORE_VERSION='310.29'))
        self.out = stack.enter_context(contextlib.redirect_stdout(io.StringIO()))
        self.confirm = stack.enter_context(patch.object(t, 'confirm', return_value=True))
        self.install = stack.enter_context(patch.object(t, 'update_ui'))
        self.opener = stack.enter_context(patch.object(t, 'build_opener', side_effect=AssertionError('unexpected network')))

    def test_order_and_strict_tags(self):
        versions = ['0.1.0', '0.2.0-beta.2', '0.2.0-beta.10', '0.2.0-rc.1', '0.2.0', '0.10.0']
        self.assertEqual(sorted(reversed(versions), key=t._version_key), versions)
        for bad in ('1.2', '01.2.3', '1.2.3-beta', '1.2.3-rc.01', '1.2.3\n', '1.2.3/../main', None):
            self.assertIsNone(t._version_key(bad))
        data = [{'tag_name':'v2.0.0','draft':True}, {'tag_name':'v1.2.3/../main','draft':False},
                {'tag_name':'v0.2.0-beta.9','draft':False}, release()]
        with patch.object(t, '_release_fetch', return_value=json.dumps(data).encode()):
            self.assertEqual(t._manager_release(), release())

    def test_manual_check_then_offline_dashboard(self):
        self.assertEqual(len(t.version_lines()), 2)
        self.assertIn('选 4', t.version_lines()[0])
        replies = [json.dumps([release()]).encode(), b'{"tag_name":"v310.30","draft":false}']
        with patch.object(t, '_release_fetch', side_effect=replies) as fetch:
            t.check_update()
            lines = t.version_lines()
            self.assertEqual(fetch.call_count, 2)
        self.assertIn('0.2.0-beta.10', lines[0])
        self.assertIn('310.30', lines[1])
        self.assertNotIn('\x1b', self.out.getvalue())
        self.assertIn('说明', self.out.getvalue())
        os.utime(self.folder/'updates.json', (1,1))
        self.assertIn('选 4', t.version_lines()[1])
        (self.folder/'updates.json').write_bytes(b'bad json')
        self.assertIn('选 4', t.version_lines()[0])

    def test_network_failure_and_unpublished(self):
        with patch.object(t, '_release_fetch', side_effect=[TimeoutError(), b'{bad']):
            t.check_update()
        self.assertTrue(all('失败' in line for line in t.version_lines()))
        with patch.object(t, '_release_fetch', side_effect=[b'[]', b'{"tag_name":"v310.29","draft":false}', b'[]']):
            t.check_update()
            t.update_manager()
        self.assertIn('暂无匹配发布', t.version_lines()[0])
        self.assertIn('一致', t.version_lines()[1])
        self.confirm.assert_not_called()
        self.install.assert_not_called()

    def test_only_the_pinned_core_gets_an_install_hint(self):
        for version,expected in [('310.34','4 → 3'),('310.35','仅提示')]:
            with self.subTest(version=version):
                t.write_json(self.folder/'updates.json',{'core':version})
                hint=t.version_lines()[1]
                self.assertIn(expected,hint)
                self.assertIn('Wire v2',hint)

    def test_verified_download_handed_to_local_update(self):
        def install(*, source):
            self.assertEqual(source.read_bytes(), SCRIPT)
            self.assertIn(self.folder, source.parents)
        self.install.side_effect = install
        with patch.object(t, '_release_fetch', side_effect=[json.dumps([release()]).encode(), SCRIPT]) as fetch:
            t.update_manager()
            self.assertEqual(fetch.call_args.args, (URL, len(SCRIPT)))
        self.install.assert_called_once()
        self.assertFalse(self.install.call_args.kwargs['source'].exists())

    def test_declined_or_downgrade_never_download(self):
        self.confirm.return_value = False
        with patch.object(t, '_manager_release', return_value=release()):
            t.update_manager()
            with patch.object(t, 'VERSION', '0.2.0'):
                t.update_manager()
        self.confirm.assert_called_once()
        self.install.assert_not_called()

    def test_refuse_unverified_or_noncanonical_asset(self):
        for changes in ({'browser_download_url':URL+'?other=1'}, {'digest':None}, {'size':2**21}, {'state':'new'}):
            info = release()
            info['assets'][0].update(changes)
            with patch.object(t, '_manager_release', return_value=info):
                self.assertRaises(t.Error, t.update_manager)
        self.install.assert_not_called()

    def test_refuse_digest_version_or_syntax_mismatch(self):
        for data in (SCRIPT.replace(b'beta.10', b'beta.11'), SCRIPT+b'VERSION = 1\n', SCRIPT+b'if\n', b'#!/bin/sh\n'):
            with patch.object(t, '_manager_release', return_value=release(data)), patch.object(t, '_release_fetch', return_value=data):
                self.assertRaises(t.Error, t.update_manager)
        with patch.object(t, '_manager_release', return_value=release()), patch.object(t, '_release_fetch', return_value=b'x'*len(SCRIPT)):
            self.assertRaises(t.Error, t.update_manager)
        self.install.assert_not_called()

    def test_redirect_and_download_limits(self):
        redirect = t._ReleaseRedirect().redirect_request
        cdn = 'https://release-assets.githubusercontent.com/github-production-release-asset-2e65be/123/abc'
        self.assertEqual(redirect(Request(URL), None, 302, '', {}, cdn).full_url, cdn)
        for source, target in ((URL, 'https://example.org/file'), (URL, cdn.replace('https:', 'http:')),
                               (URL, cdn.replace('.com/', '.com.example.org/')), (t._MANAGER_RELEASES, cdn)):
            self.assertRaises(t.Error, redirect, Request(source), None, 302, '', {}, target)
        response = io.BytesIO(b'oversize')
        response.status = 200
        self.opener.side_effect = None
        self.opener.return_value.open.return_value = response
        self.assertRaises(t.Error, t._release_fetch, URL, 5)
