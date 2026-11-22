import json
import tempfile
import unittest
from io import StringIO
from pathlib import Path
from contextlib import redirect_stdout
from unittest.mock import patch

import ai_hub as hub
import tri_ai


class FakeProc:
    def __init__(self, returncode=0, output=b'ok'):
        self.returncode = returncode
        self.pid = 4242
        self._output = output

    def communicate(self, stdin=None, timeout=None):
        return self._output, None

    def wait(self):
        return self.returncode


class AdapterTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.sample = self.root / 'sample.txt'
        self.sample.write_text('payload', encoding='utf-8')
        self.addCleanup(patch.object(hub, 'STATE_DIR', self.root / 'tri-ai-reports').start())
        self.addCleanup(patch.object(hub, 'WORK_ROOT', self.root / 'tri-ai-work').start())
        self.addCleanup(patch.object(hub, 'DATABASE', self.root / 'events.sqlite').start())
        self.addCleanup(patch.object(tri_ai, 'STATE_DIR', hub.STATE_DIR).start())
        self.addCleanup(patch.object(tri_ai, 'WORK_ROOT', hub.WORK_ROOT).start())

    def test_three_adapters_and_modes(self):
        names = {p.name for p in hub.PROVIDERS.values()}
        self.assertEqual(names, {'Codex', 'Grok Bot', 'DeepSeek Harness'})
        self.assertEqual(hub.PROVIDERS['Codex'].call_mode, 'automatic')
        self.assertEqual(hub.PROVIDERS['Codex'].routes, ('mac-cli', 'windows'))
        self.assertEqual(hub.PROVIDERS['Grok Bot'].call_mode, 'handoff')
        self.assertEqual(hub.PROVIDERS['DeepSeek Harness'].call_mode, 'handoff')
        self.assertFalse(hub.PROVIDERS['Grok Bot'].automatic_ready())
        self.assertFalse(hub.PROVIDERS['DeepSeek Harness'].automatic_ready())
        self.assertIn('mac-cli', hub.PROVIDERS['Codex'].describe()['routes'])

    def test_source_does_not_read_secrets_or_fake_deepseek(self):
        sources = [
            Path(hub.__file__).read_text(encoding='utf-8'),
            Path(tri_ai.__file__).read_text(encoding='utf-8'),
        ]
        for text in sources:
            self.assertNotIn('credentials.yaml', text)
            self.assertNotIn('read_credential', text)
            self.assertNotIn('DEEPSEEK_API_KEY', text)
            self.assertNotIn('headless', text)
            self.assertNotIn('auth.json', text)

    def test_grok_and_deepseek_are_handoff_only(self):
        for name in ('grok', 'deepseek'):
            task = tri_ai.new_task(name, '请审查', [self.sample])
            result = tri_ai.run_task(task)
            self.assertEqual(result['status'], 'handoff')
            self.assertEqual(result['route'], 'handoff')
            self.assertTrue(result['error'])
            workdir = Path(result['workdir'])
            self.assertIn(name, str(workdir))
            self.assertTrue((workdir / 'handoff-package.txt').is_file())
            self.assertTrue((workdir / 'inputs' / 'sample.txt').is_file())
            self.assertIsNone(result['pid'])

    def test_mac_cli_success_and_workdir_isolation(self):
        def runner(args, **kwargs):
            self.assertEqual(args[0], str(hub.CODEX_MAC_CLI))
            self.assertEqual(args[1], 'exec')
            self.assertIn('--sandbox', args)
            self.assertIn('read-only', args)
            self.assertNotIn('--dangerously-bypass-approvals-and-sandbox', args)
            answer = Path(args[args.index('-o') + 1])
            answer.parent.mkdir(parents=True, exist_ok=True)
            answer.write_text('ok', encoding='utf-8')
            return FakeProc(0, b'stdout-ok')

        with patch.object(type(hub.CODEX_MAC_CLI), 'is_file', lambda self: True), \
             patch('os.access', return_value=True):
            task = tri_ai.new_task('codex', '只回复 ok', [self.sample], route='mac-cli')
            result = tri_ai.run_task(task, runner=runner)
        self.assertEqual(result['status'], 'completed')
        self.assertEqual(result['route'], 'mac-cli')
        self.assertIn('codex', result['workdir'])
        self.assertIn('ok', result['output'])
        self.assertEqual(result['exit_code'], 0)

    def test_mac_cli_missing_is_not_connected(self):
        with patch.object(type(hub.CODEX_MAC_CLI), 'is_file', lambda self: False):
            task = tri_ai.new_task('codex', '探测', [self.sample], route='mac-cli')
            result = tri_ai.run_task(task)
        self.assertEqual(result['status'], 'not_connected')
        self.assertIn('Mac Codex CLI', result['error'])

    def test_windows_route_requires_approval_and_keeps_plan(self):
        task = tri_ai.new_task('codex', '生成提案', [self.sample], route='windows')
        result = tri_ai.run_task(task)
        self.assertEqual(result['status'], 'pending')
        self.assertIn('approve', result['error'])
        payload = json.loads(result['output'])
        self.assertTrue(payload['review_required'])
        self.assertEqual(payload['plan']['steps'][0]['target'], 'windows')
        self.assertEqual(payload['plan']['steps'][0]['kind'], 'ai')

    def test_cancel_pending_and_invalid_id(self):
        task = tri_ai.new_task('grok', '待审', [self.sample])
        hub.save_adapter_task(task)
        cancelled = tri_ai.cancel_task(task['id'])
        self.assertEqual(cancelled['status'], 'cancelled')
        with self.assertRaises(ValueError):
            tri_ai.cancel_task('not-a-task-id')

    def test_timeout_bounds_and_symlink_rejected(self):
        with self.assertRaises(ValueError):
            tri_ai.new_task('codex', 'x', [self.sample], timeout=4)
        link = self.root / 'link.txt'
        link.symlink_to(self.sample)
        with self.assertRaises(ValueError):
            tri_ai.main(['run', '--provider', 'grok', '--objective', 'x', '--files', str(link)])

    def test_existing_hub_export_default_still_grok(self):
        with patch('sys.argv', ['hub', 'create', 'sample', str(self.sample)]), redirect_stdout(StringIO()) as out:
            hub.main()
        task = out.getvalue().strip()
        with patch('sys.argv', ['hub', 'preview', task]), redirect_stdout(StringIO()) as out:
            hub.main()
        preview = json.loads(out.getvalue())
        self.assertEqual(preview['package']['recipient'], 'Grok Bot')

    def test_hub_export_deepseek_handoff(self):
        with patch('sys.argv', ['hub', 'create', 'sample', str(self.sample)]), redirect_stdout(StringIO()) as out:
            hub.main()
        task = out.getvalue().strip()
        with patch('sys.argv', ['hub', 'preview', task]), redirect_stdout(StringIO()) as out:
            hub.main()
        revision = json.loads(out.getvalue())['revision']
        with patch('sys.argv', ['hub', 'export', task, revision, '--reviewer', 'DeepSeek Harness']), redirect_stdout(StringIO()) as out:
            hub.main()
        payload = json.loads(out.getvalue())
        self.assertEqual(payload['recipient'], 'DeepSeek Harness')


if __name__ == '__main__':
    unittest.main()
