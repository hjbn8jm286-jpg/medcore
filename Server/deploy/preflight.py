"""Offline production checks. Never sends mail or requests a certificate."""
import os
import re
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from smtp_delivery import setting
from email_validator import validate_email, EmailNotValidError


def valid_mailbox(value):
    try:
        validate_email(value,check_deliverability=False,allow_display_name=False)
        return not any(token in value for token in ('REPLACE','example.com','example.invalid'))
    except EmailNotValidError:
        return False


def validate():
    errors = []
    def check(name, predicate, message):
        try:
            if not predicate(setting(name)):
                errors.append(message)
        except (ValueError, OSError):
            errors.append(message)
    check('MEDCORE_AUTH_SECRET', lambda s: len(s.encode()) >= 32 and len(set(s)) >= 12 and 'REPLACE' not in s,
          'Supply a strong MEDCORE_AUTH_SECRET via a mounted secret file (32+ bytes).')
    check('MEDCORE_DOMAIN', lambda s: bool(re.fullmatch(r'(?=.{1,253}$)(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}', s)) and not s.lower().endswith(('.invalid','.example','.test','.local','.localhost','.internal','.onion','.lan','.home','.corp','.arpa','.example.com','.example.net','.example.org')) and s.lower() not in ('example.com','example.net','example.org','localhost'),
          'Set a real public MEDCORE_DOMAIN; point DNS to the production server.')
    check('ACME_EMAIL',valid_mailbox,'Set a valid ACME_EMAIL contact; value not printed.')
    # 双通道（EMAIL_PROVIDERS）优先；未设置时保留旧的单 SMTP 校验以便平滑过渡。
    providers = [item.strip().lower() for item in os.getenv('EMAIL_PROVIDERS', '').split(',') if item.strip()]
    placeholder = lambda s: not any(x in s for x in ('REPLACE', 'example.com', 'example.invalid', '<', '>'))
    if providers:
        for name in providers:
            if name == 'aliyun':
                check('ALIYUN_DM_SMTP_HOST', placeholder, 'Configure ALIYUN_DM_SMTP_HOST.')
                check('ALIYUN_DM_USER', placeholder, 'Configure ALIYUN_DM_USER.')
                check('ALIYUN_DM_FROM', valid_mailbox, 'Set a valid ALIYUN_DM_FROM sender.')
                check('ALIYUN_DM_PASSWORD', lambda s: len(s) >= 8, 'Provide ALIYUN_DM_PASSWORD or its _FILE secret.')
                check('ALIYUN_DM_SMTP_SECURITY', lambda s: s in ('ssl', 'starttls'), 'ALIYUN_DM_SMTP_SECURITY must be ssl or starttls.')
                check('ALIYUN_DM_SMTP_PORT', lambda s: s.isascii() and s.isdigit() and 1 <= int(s) <= 65535, 'ALIYUN_DM_SMTP_PORT must be 1–65535.')
            elif name == 'resend':
                check('RESEND_API_KEY', lambda s: len(s) >= 12, 'Provide RESEND_API_KEY or its _FILE secret.')
                check('RESEND_FROM', valid_mailbox, 'Set a valid RESEND_FROM sender.')
            else:
                errors.append('Unknown email provider: ' + name)
        check('EMAIL_REQUIRE_VERIFIED_PROVIDERS', lambda s: s in ('0', '1'), 'EMAIL_REQUIRE_VERIFIED_PROVIDERS must be 0 or 1.')
        check('EMAIL_PROVIDER_PER_MINUTE', lambda s: s.isascii() and s.isdigit() and int(s) >= 1, 'EMAIL_PROVIDER_PER_MINUTE must be a positive integer.')
    else:
        check('SMTP_FROM',valid_mailbox,'Set a valid verified SMTP_FROM sender; value not printed.')
        for key in ('SMTP_HOST', 'SMTP_FROM', 'SMTP_USER', 'SMTP_PASSWORD'):
            check(key, placeholder, 'Configure '+key+' (value not printed).')
        check('SMTP_SECURITY', lambda s: s in ('ssl','starttls'), 'SMTP_SECURITY must be ssl or starttls.')
        check('SMTP_PORT', lambda s: s.isascii() and s.isdigit() and 1 <= int(s) <= 65535, 'SMTP_PORT must be 1–65535.')
    check('MEDCORE_AUTH_DB', lambda s: s.startswith('/data/') and '..' not in Path(s).parts, 'MEDCORE_AUTH_DB must be inside the persistent /data volume.')
    google_client = os.getenv("MEDCORE_GOOGLE_DESKTOP_CLIENT_ID", "")
    if google_client:
        from google_auth import CLIENT_ID_PATTERN
        if not re.fullmatch(CLIENT_ID_PATTERN, google_client):
            errors.append("Set a valid Google OAuth Desktop app client ID, or leave Google login disabled.")
    desktop_apple = os.getenv("MEDCORE_APPLE_DESKTOP_ENABLED", "0")
    if desktop_apple not in ("0", "1"):
        errors.append("MEDCORE_APPLE_DESKTOP_ENABLED must be 0 or 1.")
    if desktop_apple == "1":
        required = ("APPLE_CLIENT_ID", "APPLE_PRIVATE_KEY_FILE", "APPLE_TEAM_ID", "APPLE_KEY_ID")
        if not all(os.getenv(key) for key in required):
            errors.append("Apple desktop login requires all Apple signing settings; values not printed.")
        else:
            key_path = Path(os.environ["APPLE_PRIVATE_KEY_FILE"])
            if not key_path.is_file() or not os.access(key_path, os.R_OK):
                errors.append("Apple desktop login requires a readable mounted signing key; path not printed.")
        if (os.getenv("MEDCORE_APPLE_WEB_CLIENT", "app.medcore.web") != "app.medcore.web" or
            os.getenv("MEDCORE_APPLE_WEB_CALLBACK", "https://api.getmedcore.com/v1/auth/apple/web/callback")
                != "https://api.getmedcore.com/v1/auth/apple/web/callback"):
            errors.append("Apple desktop login requires the exact configured Services ID and callback used by the release client.")
    return errors


if __name__ == '__main__':
    errors = validate()
    for error in errors: print('ERROR: ' + error)
    if not errors: print('Offline checks passed. DNS, ACME issuance, mail delivery, SPF/DKIM/DMARC and Apple/Google login still require production verification.')
    raise SystemExit(bool(errors))
