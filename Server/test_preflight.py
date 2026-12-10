import os
import tempfile
import unittest
from unittest.mock import patch
from deploy.preflight import validate

# All values below are offline test fixtures, not production configuration.
FIXTURE = dict(ACME_EMAIL='ops@offline-fixture-domain.com',MEDCORE_DOMAIN='sync.offline-fixture-domain.com',MEDCORE_AUTH_DB='/data/test.sqlite',
               MEDCORE_AUTH_SECRET='TESTONLY-Abc0123456789-zyxWVUTSRQPONMLK',SMTP_HOST='smtp.offline-fixture-domain.com',
               SMTP_FROM='test@offline-fixture-domain.com',SMTP_USER='test-user',SMTP_PASSWORD='test-only-password',
               SMTP_PORT='465',SMTP_SECURITY='ssl')

class PreflightTest(unittest.TestCase):
    def test_apple_desktop_opt_in_checks_before_start(self):
        with tempfile.NamedTemporaryFile() as key:
            enabled = dict(FIXTURE, MEDCORE_APPLE_DESKTOP_ENABLED="1", APPLE_CLIENT_ID="fixture.mac",
                           APPLE_PRIVATE_KEY_FILE=key.name, APPLE_TEAM_ID="fixture", APPLE_KEY_ID="fixture")
            with patch.dict(os.environ, enabled, clear=True):
                self.assertEqual(validate(), [])
                with patch.dict(os.environ, {"APPLE_PRIVATE_KEY_FILE": key.name+".missing"}):
                    self.assertTrue(any("mounted signing key" in e for e in validate()))
                with patch.dict(os.environ, {"MEDCORE_APPLE_WEB_CALLBACK": "https://wrong.example/callback"}):
                    self.assertTrue(any("exact configured Services ID and callback" in e for e in validate()))
            with patch.dict(os.environ, dict(FIXTURE, MEDCORE_APPLE_DESKTOP_ENABLED="1"), clear=True):
                self.assertTrue(any("requires all Apple signing settings" in e for e in validate()))
            with patch.dict(os.environ, dict(FIXTURE, MEDCORE_APPLE_DESKTOP_ENABLED="true"), clear=True):
                self.assertTrue(any("must be 0 or 1" in e for e in validate()))

    def test_offline_shape_checks_only(self):
        with patch.dict(os.environ,FIXTURE,clear=True):self.assertEqual(validate(),[])
    def test_missing_production_inputs_fail_closed(self):
        with patch.dict(os.environ,{},clear=True):self.assertGreaterEqual(len(validate()),8)
    def test_local_or_placeholder_domains_rejected(self):
        for domain in ['medcore.local','medcore.internal','sync.example.com','example.net','localhost','127.0.0.1']:
            with patch.dict(os.environ,{**FIXTURE,'MEDCORE_DOMAIN':domain},clear=True):
                self.assertTrue(any('MEDCORE_DOMAIN' in error for error in validate()))
    def test_invalid_domain_secret_storage_and_plain_smtp(self):
        with patch.dict(os.environ,{**FIXTURE,'MEDCORE_DOMAIN':'example.com','MEDCORE_AUTH_SECRET':'REPLACE','SMTP_SECURITY':'plain','MEDCORE_AUTH_DB':'/tmp/lost-on-restart.sqlite'},clear=True):
            errors=' '.join(validate())
            for name in ('MEDCORE_DOMAIN','MEDCORE_AUTH_SECRET','SMTP_SECURITY','MEDCORE_AUTH_DB'):self.assertIn(name,errors)
            self.assertNotIn(FIXTURE['SMTP_PASSWORD'],errors)
