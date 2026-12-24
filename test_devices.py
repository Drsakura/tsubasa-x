"""Synthetic devices only. No privileged network or service operations."""
import contextlib
import copy
import io
from pathlib import Path
import socket
import tempfile
import threading
import unittest
from unittest.mock import patch
from urllib.parse import urlsplit,parse_qs

import tbsx as t
from test_tbsx import line, legacy


class Devices(unittest.TestCase):
    def setUp(self):
        s = self.stack = contextlib.ExitStack()
        self.addCleanup(s.close)
        self.root = p = Path(s.enter_context(tempfile.TemporaryDirectory()))
        s.enter_context(patch.multiple(t,BASE=p,LIB=p/'lib',BIN=p/'bin',LEGACY_BIN=p/'alias',
            UNIT=p/'service',INIT_DIR=p/'init',OPENRC=False,CORE=t.CORE,CORE_VERSION=t.CORE_VERSION,SERVICE=t.SERVICE))
        self.out=s.enter_context(contextlib.redirect_stdout(io.StringIO()))
        s.enter_context(patch.object(t,'run',side_effect=AssertionError('unexpected host command')))
        s.enter_context(patch.object(t,'confirm',return_value=True))
        s.enter_context(patch.object(t,'lock',return_value=contextlib.nullcontext()))
        s.enter_context(patch.object(t,'routes',return_value=[]))
        s.enter_context(patch.object(t,'bind_check'))
        s.enter_context(patch.object(t,'wan',return_value='eth0'))
        s.enter_context(patch.object(t,'state_of',return_value='inactive'))
        s.enter_context(patch.object(t,'enabled',return_value=False))
        t.select_core(t.TARGET_CORE)
        self.d = t.as_multi(line())
        t.persist(self.d)
        t.write_json(p/'installed.json',dict(version=t.VERSION,core=t.CORE_VERSION,arch='amd64',init='systemd',host=self.d['host']))
        self.p = t.parser()

    def cmd(self,*args):
        return t.dispatch(self.p.parse_args(args))

    def add(self):
        self.cmd('device','add','--name','手机')
        return t.get(1)

    def test_generated_toml_and_unique_exports(self):
        try:
            import tomllib
        except ImportError:
            self.skipTest('requires Python 3.11+')
        d = self.add()
        conf = tomllib.loads(t.server(d))
        self.assertTrue(conf['multi'])
        self.assertNotIn('password',conf)
        self.assertTrue(conf['control'].startswith('unix:'))
        self.assertEqual(Path(conf['peers']),t.peer_path(1))
        peers = tomllib.loads(t.peer_text(d))
        self.assertEqual(len(peers),2)
        self.assertRaises(t.Error,t.link,d)
        self.assertRaises(t.Error,t.client,d)
        for n,x in enumerate(d['devices'],2):
            c=tomllib.loads(t.client(d,x['id']))
            self.assertEqual(c['paths'],4)
            self.assertEqual(c['tun-addr'],f'10.9.0.{n}/24')
            peer=peers['dev'+x['id']]
            self.assertEqual(peer['ips'],[x['ip']])
            self.assertEqual(peer['password'],urlsplit(c['nodes'][0]).username)
            self.assertNotIn(d['devices'][3-n]['key'],t.client(d,x['id']))
        self.assertNotEqual(peers['dev01']['password'],peers['dev02']['password'])

    def test_cli_export_and_enhanced_link(self):
        d=self.add()
        out=self.root/'phone.toml'
        self.assertRaises(t.Error,self.cmd,'config','--out',str(out))
        self.assertFalse(out.exists())
        self.cmd('config','--device','2','--out',str(out))
        self.assertEqual(out.read_text(encoding='utf8'),t.client(d,'02'))
        self.assertRaises(FileExistsError,self.cmd,'config','--device','2','--out',str(out))
        with contextlib.redirect_stderr(io.StringIO()) as err:
            self.cmd('link','--device','02','--enhanced')
        link=urlsplit(self.out.getvalue().splitlines()[-1])
        self.assertEqual(link.geturl(),t.link(d,'02'))
        self.assertEqual(parse_qs(link.query)['ip'],['10.9.0.3/24'])
        self.assertEqual(parse_qs(link.query)['tun'],['10.9.0.3/24'])
        self.assertEqual(parse_qs(link.query)['paths'],['4'])
        self.assertIn('10.9.0.3/24',err.getvalue())
        self.assertNotIn(link.username,err.getvalue())

    def test_default_link_qr_and_toml_agree_on_device(self):
        d=self.add()
        uri=t.link(d,'02')
        self.assertEqual(parse_qs(urlsplit(uri).query),{
            'transport':['udp'],'obfs':['tls'],'ip':['10.9.0.3/24'],
            'tun':['10.9.0.3/24'],'paths':['4'],'fec':['true']})
        self.assertIn(uri,t.client(d,'02'))
        with contextlib.redirect_stderr(io.StringIO()) as err,patch.object(t.shutil,'which',return_value='qrencode'),patch.object(t.subprocess,'run') as qr:
            self.cmd('link','--device','02')
            self.cmd('qr','--device','02')
        self.assertEqual(self.out.getvalue().splitlines()[-1],uri)
        self.assertEqual(qr.call_args.kwargs['input'],uri)
        self.assertNotIn(uri,str(qr.call_args.args))
        self.assertIn('默认 1 路',err.getvalue())

    def test_marmot_false_and_paths_limit_are_explicit(self):
        d=t.as_multi({**legacy('03'),'fec':False},paths=16)
        params=parse_qs(urlsplit(t.link(d)).query)
        self.assertEqual(params['fec'],['false'])
        self.assertEqual(params['paths'],['16'])
        self.assertEqual(params['ip'],['10.90.3.2/24'])
        self.assertEqual(params['ip'],params['tun'])
        with contextlib.redirect_stderr(io.StringIO()) as err:
            t.show_export(d,'link')
        self.assertIn('最多导入 8 路',err.getvalue())
        self.assertIn('关闭了 FEC',err.getvalue())

    def test_v1_link_stays_unchanged(self):
        self.assertEqual(urlsplit(t.link(line())).query,'transport=udp&obfs=tls')

    def test_privacy(self):
        d=self.add()
        with patch.object(t,'live_users',return_value=None):
            for args in [('list','--json'),('info',),('status',),('device','list')]:
                self.cmd(*args)
        for x in d['devices']:
            self.assertNotIn(x['key'],self.out.getvalue())
        self.assertNotIn('devices',t.line_rows()[0])

    def test_bounds_reuse_and_no_duplicate_devices(self):
        d=copy.deepcopy(self.d)
        for n in range(2,65):
            d['devices'].append(t.new_device(d,'设备'+str(n)))
        t.validate(d)
        self.assertRaises(t.Error,t.new_device,d,'超出')
        d['devices'].pop(5)
        self.assertEqual(t.new_device(d,'替换')['ip'],'10.9.0.7')
        for change in ({'enabled':1},{'name':'[test]'},{'id':'65'},{'key':'bad'},{'ip':'10.9.0.1'},{'ip':'10.9.0.3'}):
            bad=copy.deepcopy(d); bad['devices'][0].update(change)
            self.assertRaises(t.Error,t.validate,bad)
        for k in ('name','key'):
            bad=copy.deepcopy(d); bad['devices'][0][k]=bad['devices'][1][k]
            self.assertRaises(t.Error,t.validate,bad)
        for paths in (0,17,True,'8'):
            self.assertRaises(t.Error,t.validate,dict(d,paths=paths))
        self.assertRaises(t.Error,self.cmd,'device','del','1')
        self.assertRaises(t.Error,self.cmd,'device','add','--name','默认设备')

    def test_paths_edit_no_restart_and_backup(self):
        d=self.add()
        with patch('builtins.input',side_effect=['','','','','8']):
            self.cmd('edit','1')
        self.assertIn('paths = 8',t.client(t.get(1),'2'))
        snapshot=t.backup()
        t.drop_files('01')
        self.assertFalse(t.peer_path(1).exists())
        t.restore(snapshot)
        self.assertEqual(t.get(1),dict(d,paths=8))
        t.in_sync(t.get(1))

    def online(self):
        t.state_of.return_value='active'
        self.rules=t.rule_specs(self.d,'eth0')
        t.write_json(t.rules_path('01'),dict(profile=t.PROFILE,hosts=[2],dev='eth0',ports=self.d['ports']))
        def ipt(spec,op):
            if op=='-C': return spec in self.rules
            if op=='-D': self.rules.remove(spec)
            elif op=='-I': self.rules.append(spec)
            else: self.fail('invalid op')
            return True
        self.stack.enter_context(patch.object(t,'ipt',side_effect=ipt))
        self.reloads=[]
        def control(node,reload=False):
            if reload:
                self.assertEqual(t.peer_path(1).read_bytes(),t.peer_text(node).encode())
                self.reloads.append(node)
                return {}
            return [dict(name='dev'+x['id'],sessions=int(x['enabled']),bytes_from_client=1024,bytes_to_client=2048) for x in node['devices']]
        self.stack.enter_context(patch.object(t,'control',side_effect=control))

    def check_rules(self,d):
        t.in_sync(d)
        self.assertEqual(t.get(1),d)
        self.assertCountEqual(self.rules,t.rule_specs(d,'eth0'))
        self.assertCountEqual(self.rules,t.load_rules('01'))

    def test_hot_lifecycle_and_counters(self):
        self.online()
        d=self.add()
        self.check_rules(d)
        self.assertEqual(len(self.rules),7)
        self.assertIn('在线 2/2',t.usage_summary(d))
        self.assertIn('2.0KiB',t.usage_summary(d))
        self.cmd('device','rename','2','--name','iPhone')
        self.assertEqual(len(self.reloads),1)
        self.cmd('device','disable','02')
        self.check_rules(t.get(1))
        self.assertIn('refuse = "disabled"',t.peer_text(t.get(1)))
        self.assertRaises(t.Error,t.link,t.get(1),'02')
        self.assertEqual(len(self.rules),4)
        self.cmd('device','enable','02')
        self.cmd('device','reset','2')
        self.assertNotEqual(t.link(t.get(1),'2'),t.link(d,'2'))
        self.assertEqual(t.link(t.get(1),'1'),t.link(d,'1'))
        self.cmd('device','del','02')
        self.check_rules(self.d)
        self.assertEqual(len(self.reloads),5)

    def test_control_error_restores_disk_and_rules(self):
        self.online()
        real=t.control.side_effect
        def fail(d,reload=False):
            if reload and len(d['devices'])>1: raise TimeoutError()
            return real(d,reload)
        t.control.side_effect=fail
        self.assertRaisesRegex(t.Error,'已恢复',self.add)
        self.check_rules(self.d)
        self.assertEqual(self.reloads,[self.d])

    def test_partial_rule_failure_before_reload(self):
        self.online()
        real=t.ipt.side_effect
        def fail(r,op):
            if op=='-I' and r[0]=='nat': raise t.Error('failed')
            return real(r,op)
        t.ipt.side_effect=fail
        self.assertRaisesRegex(t.Error,'已恢复',self.add)
        self.check_rules(self.d)
        self.assertFalse(self.reloads)

    def test_compensate_failed_removal(self):
        self.online(); d=self.add(); real=t.ipt.side_effect
        def fail(r,op):
            if op=='-D' and r[0]=='nat': raise t.Error('failed')
            return real(r,op)
        t.ipt.side_effect=fail
        self.assertRaisesRegex(t.Error,'已恢复',self.cmd,'device','del','2')
        self.check_rules(d)
        self.assertEqual(self.reloads[-1],d)

    def test_external_peer_edit_is_preserved(self):
        t.peer_path(1).write_bytes(b'external')
        self.assertRaisesRegex(t.Error,'外部修改',self.add)
        self.assertEqual(t.peer_path(1).read_bytes(),b'external')

    def test_http_wire_over_local_socketpair(self):
        # Verify the actual HTTP bytes, replacing only Unix socket setup on Windows.
        requests=[]
        def serve(sock):
            with sock:
                data=b''
                while b'\r\n\r\n' not in data:
                    part=sock.recv(4096)
                    if not part: return
                    data+=part
                requests.append(data.split(b'\r\n')[0])
                body=(b'{"added":[],"changed":[],"removed":[]}' if data.startswith(b'POST') else
                      b'[{"name":"dev01","sessions":1,"bytes_from_client":1,"bytes_to_client":2}]')
                sock.sendall(b'HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n'+body)
        for reload in (False,True):
            c,s=socket.socketpair()
            with c,patch.object(socket,'AF_UNIX',getattr(socket,'AF_UNIX',1),create=True),patch.object(socket,'socket') as create:
                proxy=create.return_value.__enter__.return_value
                proxy.makefile=c.makefile; proxy.sendall=c.sendall
                thread=threading.Thread(target=serve,args=(s,),daemon=True);thread.start()
                if reload: self.assertEqual(t.control(self.d,True)['added'],[])
                else: self.assertIn('在线 1/1',t.usage_summary(self.d))
                thread.join(2)
        self.assertEqual(requests,[b'GET /v1/users HTTP/1.1',b'POST /v1/reload HTTP/1.1'])

    def migration(self,rc=False,active=False,old=None,version=t.OLD_CORE):
        t.drop_files('01')
        old=old or line()
        t.select_core(version)
        t.OPENRC=rc
        t.persist(old)
        t.CORE.parent.mkdir(parents=True); t.CORE.write_bytes(version.encode())
        t.LEGACY_BIN.write_bytes(t.alias_script().encode())
        if rc:
            t.INIT_DIR.mkdir(); t.atomic(t.init_path('01'),t.openrc_script('01'))
        else: t.atomic(t.UNIT,t.SERVICE)
        t.write_json(self.root/'installed.json',dict(core=version,version=t.VERSION,init='openrc' if rc else 'systemd',arch='amd64'))
        t.run.side_effect=None
        t.state_of.return_value='active' if active else 'inactive'
        self.stack.enter_context(patch.object(t.platform,'machine',return_value='x86_64'))
        self.stack.enter_context(patch.object(t,'BINARY_HASHES',{v:{'amd64':t.digest(v.encode())} for v in (t.OLD_CORE,*t.WIRE_V2)}))
        self.stack.enter_context(patch.object(t,'download',return_value=t.TARGET_CORE.encode()))
        self.stack.enter_context(patch.object(t,'verify_core'))
        self.stack.enter_context(patch.object(t,'stop'))
        self.stack.enter_context(patch.object(t,'start'))

    def test_beta1_rolling_update_preserves_every_device_and_current_edits(self):
        d=self.add()
        d['devices'][0]['enabled']=False
        d.update(paths=8,mbps=200,ports='17000-17007')
        self.migration(active=True,old=d,version=t.PREVIOUS_CORE)
        files=[t.BASE/'01.json',t.BASE/'01.toml',t.peer_path('01')]
        before=[f.read_bytes() for f in files]
        with patch.object(t,'persist',side_effect=AssertionError('must not regenerate device data')):
            self.cmd('upgrade-core')
        self.assertEqual([f.read_bytes() for f in files],before)
        self.assertEqual(t.get(1),d)
        self.assertIn('310.34',t.UNIT.read_text(encoding='utf8'))
        self.assertNotIn('破坏性更新',self.out.getvalue())
        self.assertEqual(t.CORE_VERSION,t.TARGET_CORE)
        self.assertFalse(self.cmd('upgrade-core'))
        t.download.assert_called_once()
        updated=copy.deepcopy(d); updated['devices'][1]['name']='改名后';t.persist(updated)
        self.cmd('rollback-core')
        self.assertEqual(t.CORE_VERSION,t.PREVIOUS_CORE)
        self.assertEqual(t.get(1),updated)
        t.in_sync(updated)
        self.assertEqual(t.start.call_count,2)
        self.assertRaisesRegex(t.Error,'没有旧核心',self.cmd,'rollback-core')

    def test_beta1_openrc_keeps_stopped_and_v1_rollback_guard(self):
        self.migration(rc=True,old=self.d,version=t.PREVIOUS_CORE)
        marker=t.BASE/'installed.json'
        t.write_json(marker,{**t.read_json(marker),'core_rollback':t.record_fingerprint(self.d)})
        p=t.LIB/t.OLD_CORE/'tsubasa-tun';p.parent.mkdir();p.write_bytes(t.OLD_CORE.encode())
        self.cmd('upgrade-core'); t.check_init('01')
        self.assertEqual(t.read_json(marker)['previous_v2'],t.PREVIOUS_CORE)
        self.cmd('rollback-core'); t.check_init('01')
        self.assertEqual(t.CORE_VERSION,t.PREVIOUS_CORE)
        self.cmd('rollback-core'); t.check_init('01')
        self.assertEqual(t.CORE_VERSION,t.OLD_CORE)
        self.assertEqual(t.get(1),line())
        t.start.assert_not_called();t.run.assert_not_called()

    def test_beta1_failed_upgrade_restores_service_and_metadata(self):
        d=self.add(); self.migration(active=True,old=d,version=t.PREVIOUS_CORE)
        original=t.read_json(t.BASE/'installed.json')
        t.start.side_effect=[t.Error('new core not healthy'),None]
        self.assertRaisesRegex(t.Error,'已恢复 310.29',self.cmd,'upgrade-core')
        self.assertEqual(t.CORE_VERSION,t.PREVIOUS_CORE)
        self.assertEqual(t.read_json(t.BASE/'installed.json'),original)
        self.assertIn('310.29',t.UNIT.read_text(encoding='utf8'))
        t.in_sync(d);self.assertEqual(t.get(1),d)
        self.assertEqual(t.start.call_count,2)

    def test_beta1_backup_and_new_node_still_use_multi(self):
        t.select_core(t.PREVIOUS_CORE)
        d=self.add(); snapshot=t.backup(); t.drop_files('01')
        self.assertIn('devices',t.new_line('test','node.example','17000'))
        self.assertIn('Wire v2',t.version_lines()[1])
        t.select_core(t.TARGET_CORE)
        t.restore(snapshot); t.in_sync(d)
        self.assertEqual(t.get(1),d)

    def test_untrusted_rollback_target_cannot_select_a_path(self):
        self.migration(old=self.d,version=t.TARGET_CORE)
        marker=t.BASE/'installed.json'
        t.write_json(marker,{**t.read_json(marker),'previous_v2':'../other'})
        self.assertRaisesRegex(t.Error,'记录无效',self.cmd,'rollback-core')
        t.verify_core.assert_not_called();t.stop.assert_not_called()

    def test_no_rollback_to_modified_v2_core(self):
        self.migration(old=self.d,version=t.PREVIOUS_CORE)
        old=t.CORE; self.cmd('upgrade-core');old.write_bytes(b'unexpected')
        t.stop.reset_mock()
        self.assertRaisesRegex(t.Error,'原核心缺失或有变化',self.cmd,'rollback-core')
        t.stop.assert_not_called()
        self.assertEqual(t.CORE_VERSION,t.TARGET_CORE)

    def test_migration_and_rollback_preserve_credentials(self):
        self.migration(active=True)
        original=t.UNIT.read_bytes()
        self.cmd('upgrade-core')
        self.assertEqual(t.get(1),self.d)
        self.assertIn(b'310.34',t.UNIT.read_bytes())
        self.assertEqual(urlsplit(t.link(line())).netloc,urlsplit(t.link(t.get(1))).netloc)
        self.assertEqual(parse_qs(urlsplit(t.link(t.get(1))).query)['ip'],['10.9.0.2/24'])
        self.assertNotIn(line()['key'],(self.root/'installed.json').read_text(encoding='utf8'))
        self.cmd('rollback-core')
        self.assertEqual(t.UNIT.read_bytes(),original)
        self.assertEqual(t.get(1),line())
        self.assertFalse(t.peer_path(1).exists())
        self.assertEqual(t.start.call_count,2)
        self.assertEqual(t.read_json(self.root/'installed.json')['core'],t.OLD_CORE)

    def test_openrc_legacy_preserved_while_stopped(self):
        self.migration(rc=True,old=legacy())
        self.cmd('upgrade-core'); t.check_init('01')
        self.assertIn('10.90.1.2/24',t.client(t.get(1)))
        self.cmd('rollback-core'); t.check_init('01')
        self.assertEqual(t.get(1),legacy())
        t.start.assert_not_called()
        t.run.assert_not_called()

    def test_core_failure_restores_running_node(self):
        self.migration(active=True)
        t.start.side_effect=[t.Error('failed'),None]
        self.assertRaisesRegex(t.Error,'已恢复',self.cmd,'upgrade-core')
        self.assertEqual(t.get(1),line());t.in_sync(line())
        self.assertFalse(t.peer_path(1).exists())
        self.assertEqual(t.start.call_args.args[0],line())
        self.assertEqual(t.CORE_VERSION,t.OLD_CORE)

    def test_stale_menu_selection_rejected(self):
        args=self.p.parse_args(['device','disable','01'])
        args.expected_node=t.record_fingerprint({'01':self.d})
        d=self.add()
        self.assertRaisesRegex(t.Error,'另一终端',t.execute,args)
        self.assertEqual(t.get(1),d)

    def test_declining_upgrade_keeps_service_and_core(self):
        self.migration(active=True)
        t.confirm.return_value=False
        self.assertRaisesRegex(t.Error,'已取消',self.cmd,'upgrade-core')
        self.assertIn('破坏性更新',self.out.getvalue())
        self.assertIn('第三方客户端',self.out.getvalue())
        t.download.assert_not_called();t.stop.assert_not_called()
        self.assertEqual(t.get(1),line())

    def test_do_not_report_an_unknown_control_as_online(self):
        for result in ([],[{}],None,[{'name':'dev01','sessions':1}]):
            with patch.object(t,'control',return_value=result):
                self.assertIn('暂无实时统计',t.usage_summary(self.d))
        with patch.object(t,'control',side_effect=TimeoutError()):
            self.assertIn('暂无实时统计',t.usage_summary(self.d))

    def test_core_rollback_refuses_to_erase_new_devices(self):
        self.migration(); self.cmd('upgrade-core'); d=self.add()
        self.assertRaisesRegex(t.Error,'拒绝覆盖',self.cmd,'rollback-core')
        self.assertEqual(t.get(1),d)

    def test_manager_upgrade_rc6_and_rollback(self):
        self.migration()
        meta=t.read_json(self.root/'installed.json'); meta['version']='0.1.0-rc.6'
        t.write_json(self.root/'installed.json',meta)
        t.BIN.write_bytes(b'rc6')
        with patch.object(t,'RC6_SHA256',t.digest(b'rc6')),patch.object(t,'output',side_effect=[t.VERSION+' / core 301.01','0.1.0-rc.6 / core 301.01']):
            t.update_ui()
            self.assertEqual(t.BIN.read_bytes(),Path(t.__file__).read_bytes())
            t.rollback_ui()
        self.assertEqual(t.get(1),line());t.in_sync(line())
        self.assertEqual(t.BIN.read_bytes(),b'rc6')
        t.stop.assert_not_called()
