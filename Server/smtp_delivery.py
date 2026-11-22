"""SMTP transport; credentials are supplied at runtime, never stored in source."""
import os
import smtplib
import ssl
from email.message import EmailMessage
from pathlib import Path


def setting(name, default=None):
    filename = os.getenv(name + '_FILE')
    if filename and os.getenv(name):
        raise ValueError('Use either ' + name + ' or its _FILE variant')
    value = Path(filename).read_text().strip() if filename else os.getenv(name, default)
    if value is None or not value or '\r' in value or '\n' in value:
        raise ValueError('Missing or invalid ' + name)
    return value


def send_code(address, code, *, reset=False, purpose=None):
    mode = setting('SMTP_SECURITY', 'ssl')
    if mode not in ('ssl', 'starttls'):
        raise ValueError('SMTP_SECURITY must be ssl or starttls; plaintext SMTP is forbidden')
    port = int(setting('SMTP_PORT', '465' if mode == 'ssl' else '587'))
    if not 1 <= port <= 65535:
        raise ValueError('Invalid SMTP_PORT')
    message = EmailMessage()
    purpose = purpose or ('密码重置' if reset else '登录')
    message['From'], message['To'], message['Subject'] = setting('SMTP_FROM'), address, f'MedCore {purpose}验证码'
    message.set_content(f'本次{purpose}验证码为 {code}，十分钟内有效。非本人操作请忽略。')
    context = ssl.create_default_context()
    if mode == 'ssl':
        connection = smtplib.SMTP_SSL(setting('SMTP_HOST'), port, timeout=12, context=context)
    else:
        connection = smtplib.SMTP(setting('SMTP_HOST'), port, timeout=12)
    with connection as smtp:
        if mode == 'starttls':
            smtp.ehlo()
            smtp.starttls(context=context)
            smtp.ehlo()
        smtp.login(setting('SMTP_USER'), setting('SMTP_PASSWORD'))
        smtp.send_message(message)
