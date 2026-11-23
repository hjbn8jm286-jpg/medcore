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
