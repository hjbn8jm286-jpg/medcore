import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from contextlib import redirect_stdout
from io import StringIO

import ai_hub as hub


class HubTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.file = self.root/'sample.txt'
        self.file.write_text('original')
        setting = patch.object(hub,'DATABASE',self.root/'events.sqlite')
        setting.start()
        self.addCleanup(setting.stop)

    def command(self,*args):
        with patch('sys.argv',['hub',*map(str,args)]), redirect_stdout(StringIO()) as out:
            hub.main()
            return out.getvalue().strip()

    def test_binding_and_manual_cancellation(self):
        task = self.command('create','sample', self.file)
        preview = json.loads(self.command('preview',task))
        with self.assertRaises(ValueError):
            self.command('export',task,'wrong')
        self.command('export',task,preview['revision'])
        self.command('cancel',task)
        with self.assertRaises(ValueError):
            self.command('review',task,preview['revision'],self.file)

    def test_immutable_snapshot_and_duplicate_review(self):
        task = self.command('create','sample',self.file)
        rev = json.loads(self.command('preview',task))['revision']
        self.file.write_text('review')
        self.assertEqual(json.loads(self.command('export',task,rev))['files']['sample.txt'],'original')
        for _ in range(2):
            self.command('review',task,rev,self.file)
        self.assertEqual(len(json.loads(self.command('report',task))['events']),3)

    def test_skipped_runtime(self):
        (self.root/'win.log').write_text('Python suite skipped: interpreter unavailable')
        status,_ = hub.classify(dict(codes={'win':0},verified=True,logs=self.root),0)
        self.assertEqual(status,'partial')

    def test_symlink(self):
        link = self.root/'link'
        link.symlink_to(self.file)
        with self.assertRaises(ValueError):
            hub.bundle([link])
