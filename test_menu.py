"""Offline interaction tests: never touch services, real records or the network."""
import contextlib
import io
import re
import unittest
from unittest.mock import patch

import tbsx as t


class MenuTests(unittest.TestCase):
    def setUp(self):
        self.d = dict(id='01', name='示例节点', ports='15300-15303', profile=t.PROFILE,
                      fec=True, paths=4, devices=[dict(id='01', name='电脑', enabled=True,
                                                     key='e'*64, ip='10.9.0.2')])
        self.rows = [dict(id='01', state='active', boot=True)]
        stack = contextlib.ExitStack()
        self.addCleanup(stack.close)
        self.out = stack.enter_context(contextlib.redirect_stdout(io.StringIO()))
        for name,value in [('terminal',False), ('line_rows',self.rows), ('records',{'01':self.d}),
                           ('menu_system',['Linux · amd64']), ('usage_summary','在线设备 1 / 1'),
                           ('version_lines',['脚本 rc.7 · 有新版本', '核心 310.29 · 已是最新'])]:
            stack.enter_context(patch.object(t,name,return_value=value))
        stack.enter_context(patch.object(t,'device_lines',return_value=['  设备','  01  电脑']))
        self.execute = stack.enter_context(patch.object(t,'execute'))
        self.p = t.parser()
        self.parse = stack.enter_context(patch.object(self.p,'parse_args',wraps=self.p.parse_args))

    def select(self,*keys):
        with patch('builtins.input',side_effect=keys):
            t.menu(self.p)
        return self.out.getvalue()

    def action(self,cmd):
        return t.menu_action(self.p,cmd,self.rows,self.d)

    def test_home_refresh_submenu_and_back(self):
        with patch.object(t,'terminal',return_value=True), patch.object(t.time,'sleep') as delay, \
             patch.dict(t.os.environ,{'TBSX_NO_ANIMATION':'','TSUX_NO_ANIMATION':''}):
            text = self.select('','1','1','','0','0')
        self.assertEqual(text.count('\033[?1049h'),1)
        self.assertEqual(text.count('\033[?1049l'),1)
        self.assertGreaterEqual(text.count('\033[H\033[2J'),5)
        self.assertTrue(delay.called)
        self.assertIn('有新版本',text)
        self.assertIn('在线设备 1 / 1',text)
        self.assertNotIn('e'*64,text)
        self.assertNotIn('10.9.0.2',text)
        self.parse.assert_called_once_with(['info','01'])
        self.assertIs(self.execute.call_args.args[0].interactive,True)

    def test_create_when_empty(self):
        self.rows.clear()
        self.assertIn('创建节点',self.select('1','','0'))
        self.parse.assert_called_once_with(['add'])
        self.assertTrue(self.execute.call_args.args[0].interactive)

    def test_explicit_confirmation(self):
        with patch('builtins.input',return_value=''):
            for cmd in ('stop','restart','config','qr','bbr enable','bbr restore','firewall fix'):
                self.action(cmd)
        self.execute.assert_not_called()
        self.assertNotIn('e'*64,self.out.getvalue())
        # Selecting link directly must not ask for confirmation (confirm call count == 0).
        with patch.object(t,'confirm',side_effect=AssertionError('link must not confirm')) as c:
            self.action('link')
            c.assert_not_called()
        self.parse.assert_called_with(['link','01','--device','01'])

    def test_single_device_automatic_and_multiple_selection(self):
        self.select('2','2','','0','0')
        self.parse.assert_called_once_with(['link','01','--device','01'])
        self.d['devices'].append(dict(id='04',name='手机',enabled=False,key='b'*64,ip='10.9.0.3'))
        with patch('builtins.input',side_effect=['4','y','04','01','','99']):
            self.action('config')
            self.parse.assert_called_with(['config','01','--device','04'])
            self.action('device toggle')
            self.parse.assert_called_with(['device','enable','04'])
            self.action('device toggle')
            self.parse.assert_called_with(['device','disable','01'])
            self.action('qr')
            self.assertRaises(t.Error,self.action,'device del')
        self.assertEqual(self.execute.call_count,4)
        self.assertNotIn('b'*64,self.out.getvalue())

    def test_legacy_without_devices(self):
        self.d.pop('devices')
        self.assertNotIn('添加设备',self.select('2','4','y','','0','0'))
        self.parse.assert_called_once_with(['config','01'])

    def test_update_and_rollback_leave_menu(self):
        for pick,cmd in [('2','update'),('3','upgrade-core'),('4','rollback-core'),('5','rollback-ui')]:
            with self.subTest(cmd=cmd):
                self.select('4',pick)
                self.parse.assert_called_with([cmd])
        self.select('4','1','','0','0')
        self.parse.assert_called_with(['check-update'])

    def test_restore_with_spaces_and_cancel(self):
        with patch('builtins.input',side_effect=['','/backup/my file.json']):
            self.action('restore')
            self.execute.assert_not_called()
            self.action('restore')
        self.assertEqual(self.execute.call_args.args[0].file,'/backup/my file.json')

    def test_narrow_display_and_paging(self):
        self.d['name'] = '新加坡节点'*9
        with patch.object(t,'terminal',return_value=True):
            for w,h in [(24,18),(39,22),(60,24),(79,24),(99,32)]:
                for section in ['',*t.MENU_TITLES]:
                    choices = t.menu_choices(section,self.rows,self.d)
                    info = t.menu_overview(section,self.rows,self.d)
                    if section=='2':
                        info = [f'{n:02}  设备' for n in range(1,65)]
                    text,page = t.menu_dashboard(section,choices,info,w,h,-1)
                    if section=='2':
                        self.assertGreater(page,0)
                        self.assertIn('64  设备',text)
                    self.assertLess(len(text.splitlines()),h)
                    for line in re.sub(r'\x1b\[[0-9;]+m','',text).splitlines():
                        cells = sum(2 if t.unicodedata.east_asian_width(c) in 'WF' else 1 for c in line)
                        self.assertLessEqual(cells,w,(w,line))
