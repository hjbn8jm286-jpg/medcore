#!/usr/bin/env python3
"""VELTRIX Policy Engine —— 统一风险策略、集中审批与审计。

九类高风险操作必须用户明确授权：
  delete_files / system_security / network_routing / open_ports / system_package /
  paid_resources / publish / sensitive_data / production

CLI：
  policy.py check --text "删除日志并开放 8080 端口"
  policy.py approve --target <id> --note "已核对计划"
  policy.py audit [--tail 20]
"""
import argparse
import json
import re
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
AUDIT = ROOT / 'reports' / 'audit.jsonl'

RISK_CATEGORIES = {
    'delete_files': ('删除', 'rm -', 'unlink', 'truncate', '覆盖现有', '清空'),
    'system_security': ('sudo', 'chmod', 'chown', '安全配置', '防火墙', '钥匙串', 'keychain'),
    'network_routing': ('vpn', 'dns', 'route ', 'iptables', 'pfctl', '默认路由'),
    'open_ports': ('开放端口', '端口开放', '0.0.0.0', '公网监听',
                   're:开放.{0,12}端口', 're:端口.{0,8}开放'),
    'system_package': ('安装系统', 'brew install', 'apt install', 'pkgutil', '系统级组件', 'kext'),
    'paid_resources': ('付费', '购买', 'credits', 'purchase', '充值', '订阅'),
    'publish': ('发布', 'publish', 'git push', '公开', 'release', '上架'),
    'sensitive_data': ('上传到第三方', '发送数据', '外发', '敏感数据', '导出到外部'),
    'production': ('生产环境', 'production', '线上', 'prod '),
}


def now():
    return datetime.now(timezone.utc).isoformat()


def check(text):
    low = (text or '').lower()
    hits = []
    for category, words in RISK_CATEGORIES.items():
        for word in words:
            if word.startswith('re:'):
                if re.search(word[3:], low):
                    hits.append(category)
                    break
            elif word.lower() in low:
                hits.append(category)
                break
    return {'risk': 'high' if hits else 'low', 'categories': hits,
            'requires_approval': bool(hits),
            'reason': ('命中高风险类别：' + ','.join(hits)) if hits else '未命中高风险类别'}


def audit(event):
    AUDIT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    record = {'time': now(), 'id': uuid.uuid4().hex[:12], **event}
    with AUDIT.open('a', encoding='utf-8') as handle:
        handle.write(json.dumps(record, ensure_ascii=False) + '\n')
    return record


def approve(target, note):
    return audit({'kind': 'approval', 'target': target, 'note': note})


def tail(count):
    if not AUDIT.is_file():
        return []
    lines = AUDIT.read_text(encoding='utf-8').splitlines()[-count:]
    result = []
    for line in lines:
        try:
            result.append(json.loads(line))
        except ValueError:
            continue
    return result


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    check_p = sub.add_parser('check')
    check_p.add_argument('--text', required=True)
    approve_p = sub.add_parser('approve')
    approve_p.add_argument('--target', required=True)
    approve_p.add_argument('--note', default='')
    audit_p = sub.add_parser('audit')
    audit_p.add_argument('--tail', type=int, default=20)
    a = parser.parse_args(argv)

    if a.action == 'check':
        result = check(a.text)
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return 0 if result['risk'] == 'low' else 1
    if a.action == 'approve':
        print(json.dumps(approve(a.target, a.note), ensure_ascii=False, indent=2))
        return 0
    if a.action == 'audit':
        print(json.dumps(tail(a.tail), ensure_ascii=False, indent=2))
        return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
