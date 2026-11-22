import os
import tempfile
import unittest
from unittest.mock import MagicMock, patch
import smtp_delivery

BASE = dict(SMTP_HOST='smtp.invalid',SMTP_FROM='medcore@example.com',SMTP_USER='user',SMTP_PASSWORD='test-only-password')

class SMTPDeliveryTest(unittest.TestCase):
    def test_implicit_tls_and_message(self):
        with patch.dict(os.environ, BASE, clear=True), patch.object(smtp_delivery.smtplib,'SMTP_SSL') as cls:
            smtp_delivery.send_code('reader@example.com','123456')
            cls.assert_called_once()
            self.assertEqual(cls.call_args.args, ('smtp.invalid',465))
            self.assertIsNotNone(cls.call_args.kwargs['context'])
            smtp=cls.return_value.__enter__.return_value
            smtp.login.assert_called_once_with('user','test-only-password')
            self.assertEqual(smtp.send_message.call_args.args[0]['To'],'reader@example.com')
    def test_starttls_precedes_auth(self):
        with patch.dict(os.environ, {**BASE,'SMTP_SECURITY':'starttls'}, clear=True), patch.object(smtp_delivery.smtplib,'SMTP') as cls:
            smtp_delivery.send_code('reader@example.com','123456')
            smtp=cls.return_value.__enter__.return_value
            self.assertEqual([c[0] for c in smtp.method_calls], ['ehlo','starttls','ehlo','login','send_message'])
    def test_plaintext_and_header_injection_rejected(self):
        for extra in [{'SMTP_SECURITY':'plain'},{'SMTP_FROM':'a\r\nBcc:evil@example.com'},{'SMTP_PORT':'0'}]:
            with patch.dict(os.environ,{**BASE,**extra},clear=True), patch.object(smtp_delivery.smtplib,'SMTP') as cls:
                with self.assertRaises(ValueError): smtp_delivery.send_code('reader@example.com','123456')
                cls.assert_not_called()
    def test_mounted_secret_no_env_dual_source(self):
        with tempfile.NamedTemporaryFile(mode='w') as file:
            file.write('test-only\n'); file.flush()
            with patch.dict(os.environ,{'SMTP_PASSWORD_FILE':file.name},clear=True):
                self.assertEqual(smtp_delivery.setting('SMTP_PASSWORD'),'test-only')
                os.environ['SMTP_PASSWORD']='second'
                with self.assertRaises(ValueError):smtp_delivery.setting('SMTP_PASSWORD')
    def test_tls_failure_never_authenticates(self):
        with patch.dict(os.environ,{**BASE,'SMTP_SECURITY':'starttls'},clear=True), patch.object(smtp_delivery.smtplib,'SMTP') as cls:
            smtp=cls.return_value.__enter__.return_value
            smtp.starttls.side_effect=OSError('test-only TLS failure')
            with self.assertRaises(OSError):smtp_delivery.send_code('reader@example.com','123456')
            smtp.login.assert_not_called(); smtp.send_message.assert_not_called()
