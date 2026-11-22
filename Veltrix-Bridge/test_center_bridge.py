import contextlib
import io
import json
from pathlib import Path
import tempfile
import types
import unittest
from unittest.mock import patch
import center_bridge as b


class BridgeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root/'projects').mkdir()
        (self.root/'shared').mkdir()
        (self.root/'Files').mkdir()

    def test_command_change_invalidates_approval(self):
        plan = {'objective': 'review', 'steps': [{'text': 'id'}]}
        token = b.digest(b.canonical(plan))
        b.authorize(plan, token, True)
        plan['steps'][0]['text'] = 'exit 7'
        with contextlib.redirect_stdout(io.StringIO()), self.assertRaises(ValueError):
            b.authorize(plan, token)

    def test_symlink_escape_rejected(self):
        outside = self.root/'private'
        outside.write_bytes(b'private')
        (self.root/'projects/link').symlink_to(outside)
        with self.assertRaises(ValueError):
            b.selected_file(self.root/'projects/link', self.root)

    def artifact(self):
        (self.root/'Files/data').write_bytes(b'original')
        return {'name': 'data', 'size': 8, 'sha256': b.digest(b'original')}

    def state(self, art):
        return {'id': 'a'*32, 'status': 'completed', 'steps': {
            'linux': {'target': 'ubuntu', 'status': 'completed', 'result': {
                'status': 'completed', 'exit_code': 0, 'artifacts': [art]}}}}

    def test_tampering_and_traversal_rejected(self):
        art = self.artifact()
        with patch.object(b, 'SHARED', self.root):
            (self.root/'Files/data').write_bytes(b'modified')
            with self.assertRaises(ValueError): b.artifact_source(art)
            art['name'] = '../private'
            with self.assertRaises(ValueError): b.artifact_source(art)

    def test_failed_or_empty_collection_rejected(self):
        state = self.state(self.artifact())
        state['steps']['linux']['result']['exit_code'] = 7
        with self.assertRaises(ValueError): b.collect(state, self.root)
        state['steps']['linux']['result'].update(exit_code=0, artifacts=[])
        with self.assertRaises(ValueError): b.collect(state, self.root)

    def test_repeated_collection_preserves_previous_file(self):
        state = self.state(self.artifact())
        with patch.object(b, 'SHARED', self.root):
            first = b.collect(state, self.root)['files'][0]['path']
            Path(first).write_bytes(b'user edit')
            second = b.collect(state, self.root)['files'][0]['path']
        self.assertNotEqual(first, second)
        self.assertEqual(Path(first).read_bytes(), b'user edit')
        self.assertEqual(Path(second).read_bytes(), b'original')

    def test_failed_step_cannot_be_hidden_by_later_same_target(self):
        state = self.state(self.artifact())
        state['steps']['linux']['result']['exit_code'] = 7
        state['steps']['second'] = {'target': 'ubuntu', 'status': 'completed',
                                   'result': {'status': 'completed', 'exit_code': 0, 'output': ''}}
        engine = types.SimpleNamespace(validate=lambda p:p,
            run_plan=lambda p, resume=None:(state, self.root))
        with patch.object(b, 'backend', return_value=engine), patch.object(b, 'pressure', return_value={}), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(b.run_plan({'steps': [{'key': 'linux', 'target': 'ubuntu'}, {'key': 'second', 'target': 'ubuntu'}]}, self.root, 'run'), 1)

    def test_exit_zero_without_test_marker_fails(self):
        state = self.state(self.artifact())
        engine = types.SimpleNamespace(validate=lambda p:p,
            run_plan=lambda p, resume=None:(state, self.root))
        with patch.object(b, 'backend', return_value=engine), patch.object(b, 'pressure', return_value={}), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(b.run_plan({'steps': [{'key': 'linux', 'target': 'ubuntu'}]}, self.root, 'test'), 1)

    def test_directory_symlink_rejected(self):
        (self.root/'shared/received').symlink_to(self.root/'projects')
        with self.assertRaises(ValueError):
            b.collect(self.state(self.artifact()), self.root)

    def test_inconsistent_terminal_result_rejected(self):
        state = self.state(self.artifact())
        state['steps']['linux']['result']['status'] = 'cancelled'
        plan = {'steps': [{'key': 'linux', 'target': 'ubuntu'}]}
        engine = types.SimpleNamespace(validate=lambda p:p,
            run_plan=lambda p, resume=None:(state, self.root))
        with patch.object(b, 'backend', return_value=engine), patch.object(b, 'pressure', return_value={}), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(b.run_plan(plan, self.root, 'run'), 1)

    def test_missing_step_rejected(self):
        state = self.state(self.artifact())
        plan = {'steps': [{'key': 'linux', 'target': 'ubuntu'}, {'key': 'missing', 'target': 'fedora'}]}
        engine = types.SimpleNamespace(validate=lambda p:p,
            run_plan=lambda p, resume=None:(state, self.root))
        with patch.object(b, 'backend', return_value=engine), patch.object(b, 'pressure', return_value={}), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(b.run_plan(plan, self.root, 'run'), 1)

    def test_complete_run_succeeds(self):
        state = self.state(self.artifact())
        plan = {'steps': [{'key': 'linux', 'target': 'ubuntu'}]}
        engine = types.SimpleNamespace(validate=lambda p:p,
            run_plan=lambda p, resume=None:(state, self.root))
        with patch.object(b, 'backend', return_value=engine), patch.object(b, 'pressure', return_value={}), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(b.run_plan(plan, self.root, 'run'), 0)

    def test_approval_hash_alone_does_not_confirm_effects(self):
        plan = {'steps': [{'text': 'Remove-Item example -Recurse'}]}
        with self.assertRaises(ValueError):
            b.authorize(plan, b.digest(b.canonical(plan)))
        b.authorize(plan, b.digest(b.canonical(plan)), True)

    def test_memory_pressure_blocks_heavy_work_before_dispatch(self):
        for level in ('2', '4', 'unknown'):
            with patch.object(b, 'pressure', return_value={'heavy_work_recommended': False, 'pressure': level}):
                with self.assertRaises(ValueError): b.enforce_workload({'workload':'heavy'})
                b.enforce_workload({'workload':'normal'})
        with patch.object(b, 'pressure', return_value={'heavy_work_recommended':True}):
            b.enforce_workload({'workload':'heavy'})

    def test_metrics_parse_failure_cannot_succeed(self):
        state = self.state(self.artifact())
        state['steps']['linux']['result']['output'] = '{"cpus":2}'
        plan = {'steps':[{'key':'linux','target':'ubuntu'}]}
        engine = types.SimpleNamespace(validate=lambda p:p,
            run_plan=lambda p, resume=None:(state,self.root))
        with patch.object(b, 'backend', return_value=engine), patch.object(b,'pressure',return_value={}), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(b.run_plan(plan,self.root,'metrics'),1)

    def test_metrics_array_writes_failed_receipt(self):
        state = self.state(self.artifact())
        state['steps']['linux']['result']['output'] = '[]'
        plan = {'steps':[{'key':'linux','target':'ubuntu'}]}
        engine = types.SimpleNamespace(validate=lambda p:p, run_plan=lambda p,resume=None:(state,self.root))
        with patch.object(b,'backend',return_value=engine), patch.object(b,'pressure',return_value={}), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(b.run_plan(plan,self.root,'metrics'),1)
        self.assertTrue((self.root/'reports'/('a'*32+'.json')).is_file())

    def test_resume_approval_is_bound_to_run(self):
        plan = {'steps':[{'key':'one','text':'echo test'}]}
        first = b.resume_review(plan,'a'*32)
        second = b.resume_review(plan,'b'*32)
        with self.assertRaises(ValueError), contextlib.redirect_stdout(io.StringIO()):
            b.authorize(second,b.digest(b.canonical(first)),True)

    def test_pressure_rechecked_before_step_approval(self):
        calls = []
        client = types.SimpleNamespace(call=lambda *args: calls.append(args))
        guard = b.PressureClient(client,{'workload':'heavy'})
        with patch.object(b,'pressure',return_value={'heavy_work_recommended':False}):
            with self.assertRaises(ValueError): guard.call('approve',{'id':'a'*32})
        self.assertEqual(calls,[])


if __name__ == '__main__':
    unittest.main()
