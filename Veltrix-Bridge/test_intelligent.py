import copy
import json
from pathlib import Path
import tempfile
import time
import unittest
from unittest.mock import patch
import intelligent as v


class IntelligentTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name);self.project=self.root/'projects/demo';self.project.mkdir(parents=True)
        (self.project/'input.txt').write_text('original')
        self.policy=v.register(self.root,'demo',self.project)
        metric={'cpus':2,'cpu_percent':10,'memory_total_kib':4096000,'memory_free_kib':2048000,
                'disk_total_kib':10240000,'disk_free_kib':5000000,'os':'Linux','architecture':'arm64','tools':['python3'],'user':'test'}
        self.monitor={'checked':v.now(),'nodes':[{'id':'ubuntu','online':True,'resources':metric}]}
        self.registry={'observed':v.now(),'nodes':{'ubuntu':{'os':'Linux','architecture':'arm64','tools':['python3'],'task_types':['build']}}}
        v.atomic(v.config(self.root)/'monitor.json',self.monitor);v.atomic(v.config(self.root)/'capabilities.json',self.registry)
        self.workflow={'project':'demo','objective':'test','steps':[{'key':'build','command':'echo ok','effects':'workspace','idempotent':True,'files':['input.txt'],'requires':{'tools':['python3']}}]}
    def plan(self):return v.prepare(self.root,self.workflow)
    def test_compatible_selection(self):self.assertEqual(self.plan()['steps'][0]['target'],'ubuntu')
    def test_missing_tool_denied(self):
        self.workflow['steps'][0]['requires']['tools']=['swift']
        with self.assertRaises(ValueError):self.plan()
    def test_offline_denied(self):
        self.monitor['nodes'][0]['online']=False;v.atomic(v.config(self.root)/'monitor.json',self.monitor)
        with self.assertRaises(ValueError):self.plan()
    def test_stale_monitor_denied(self):
        self.monitor['checked']='2000-01-01T00:00:00+00:00';v.atomic(v.config(self.root)/'monitor.json',self.monitor)
        with self.assertRaises(ValueError):self.plan()
    def test_insufficient_memory_denied(self):
        self.workflow['steps'][0]['requires']['memory_mib']=10000
        with self.assertRaises(ValueError):self.plan()
    def test_effects_and_auto_retry(self):
        for change in ({'effects':'destructive'},{'retry':1},{'kind':'ai'}):
            with self.subTest(change=change):
                w=copy.deepcopy(self.workflow);w['steps'][0].update(change)
                with self.assertRaises(ValueError):v.prepare(self.root,w)
    def test_conflict_before_dispatch(self):
        p=self.plan();(self.project/'input.txt').write_text('modified')
        with self.assertRaisesRegex(ValueError,'changed'):
            v.execute(self.root,p,v.b.digest(v.b.canonical(p)),True)
    def test_policy_change_invalidates_plan(self):
        p=self.plan();self.policy['nodes']=[];v.atomic(v.config(self.root)/'project-demo.json',self.policy)
        with self.assertRaisesRegex(ValueError,'policy changed'):v.execute(self.root,p,v.b.digest(v.b.canonical(p)),True)
    def test_symlink_and_traversal(self):
        (self.project/'link').symlink_to(self.project/'input.txt')
        for name in ('link','../demo/input.txt','/etc/hosts'):
            with self.assertRaises(ValueError):v.file_manifest(self.policy,[name])
    def test_irreversible_retry_denied(self):
        p=self.plan();p['steps'][0]['effects']='destructive'
        v.atomic(v.config(self.root)/'executions'/p['id']/'result.json',{'status':'blocked','steps':{'build':{'status':'failed'}}})
        with self.assertRaisesRegex(ValueError,'irreversible'):v.retry(self.root,p)
    def test_uncertain_retry_denied(self):
        p=self.plan()
        for status in ('timed_out','interrupted','cancelled','submitting'):
            v.atomic(v.config(self.root)/'executions'/p['id']/'result.json',{'status':'blocked','steps':{'build':{'status':status}}})
            with self.assertRaises(ValueError):v.retry(self.root,p)
    def test_safe_retry_new_approval(self):
        p=self.plan();v.atomic(v.config(self.root)/'executions'/p['id']/'result.json',{'status':'blocked','steps':{'build':{'status':'failed'}}})
        new=v.retry(self.root,p);self.assertNotEqual(new['id'],p['id'])
        self.assertNotEqual(v.b.digest(v.b.canonical(new)),v.b.digest(v.b.canonical(p)))
    def test_bad_resource_or_identity(self):
        for text in ('[]','{}','{"cpu_percent":200}'):
            with self.assertRaises(ValueError):v.parse_sample('ubuntu',text)
    def test_missing_exit_evidence_stops_downstream(self):
        class Fake:
            def call(self,*args):return {'id':'a','status':'completed','exit_code':0,'artifacts':[]}
        client=v.PipelineClient(Fake(),self.plan(),self.root)
        with self.assertRaisesRegex(ValueError,'evidence'):client.call('task?id=a')
    def test_version_preserves_previous_bytes(self):
        result=v.version(self.root,'demo',['input.txt']);(self.project/'input.txt').write_text('new')
        self.assertEqual((Path(result['folder'])/'input.txt').read_text(),'original')
    def test_cleanup_default_dry_run_and_bound_manifest(self):
        folder=self.root/'shared/veltrix-tmp'/('a'*32);folder.mkdir(parents=True)
        v.atomic(folder/'.veltrix-owned.json',{'owner':'veltrix-v02','created_epoch':time.time()-90000})
        (folder/'temp').write_text('a');r=v.cleanup(self.root);self.assertTrue(folder.exists())
        (folder/'temp').write_text('b')
        with self.assertRaises(ValueError):v.cleanup(self.root,r['approval_sha256'],True)
        r=v.cleanup(self.root);v.cleanup(self.root,r['approval_sha256'],True);self.assertFalse(folder.exists())


if __name__=='__main__':unittest.main()
