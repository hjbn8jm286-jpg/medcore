#!/usr/bin/env python3
"""VELTRIX Shield —— 统一权限与安全中心（低/中/高三档 + 工具白名单 + 审计 + 回滚记录）。

低风险：读取已授权项目文件、查询虚拟机状态、只读诊断、隔离分支生成代码、已批准测试
         → 预先授权范围内自动执行
中风险：安装项目依赖、修改开发项目文件、启动/关闭闲置虚拟机、修改非生产测试配置
         → 需「项目授权 + 可回滚 + 资源限制」同时满足，否则请求确认
高风险：删除重要文件、修改主系统安全、VPN/DNS/默认路由、开放公网端口、处理凭据、
         付费资源、发布生产版本、修改生产数据库、不可逆操作
         → 必须用户明确确认，AI 不得自行提权

CLI：
  shield.py check --text "..." [--project P --rollback C --resources-ok]
  shield.py tool --ai claude --tool Bash
  shield.py rollback --target <plan> --commit <sha> [--reason "..."]
  shield.py audit [--tail 20]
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

HIGH_RISK = {
    'delete_files': ('删除', 'rm -', 'unlink', 'truncate', '覆盖现有', '清空'),
    'system_security': ('sudo', 'chmod', 'chown', '安全配置', '防火墙', '钥匙串', 'keychain'),
    'network_routing': ('vpn', 'dns', 'route ', 'iptables', 'pfctl', '默认路由'),
    'open_ports': ('开放端口', '端口开放', '0.0.0.0', '公网监听', 're:开放.{0,12}端口', 're:端口.{0,8}开放'),
    'credentials': ('凭据', '密钥', 'private key', 'token'),
    'paid': ('付费', '购买', 'credits', 'purchase', '充值', '订阅'),
    'publish': ('发布生产', '发布', 'publish', 'git push', '公开', 'release', '上架'),
    'production': ('生产环境', 'production', '线上', 'prod '),
    'irreversible': ('不可逆', '无法恢复'),
}
MEDIUM_RISK = {
    'install_deps': ('安装依赖', '安装项目依赖', 'pip install', 'npm install', 'cargo add', 'brew install'),
    'modify_project': ('修改开发项目', '改代码', '修改项目文件'),
    'vm_lifecycle': ('启动虚拟机', '关闭虚拟机', '停止虚拟机', '闲置虚拟机'),
    'test_env_config': ('测试环境配置', '测试配置'),
}
LOW_RISK = {
    'read': ('读取', '查看', '查询'),
    'readonly_diag': ('只读', '诊断', '检查'),
    'isolated_branch': ('隔离分支', '独立分支'),
    'approved_test': ('已批准测试', '运行测试'),
}

# AI 工具调用白名单：写凭据/提权类工具默认全部禁止
TOOL_WHITELIST = {
    'codex': {'Read', 'Glob', 'Grep', 'Edit', 'Write', 'Bash', 'apply_patch'},
    'claude': {'Read', 'Glob', 'Grep', 'search', 'desktop_launch', 'desktop_stop'},
    'deepseek': {'Read', 'Glob', 'Grep', 'desktop_launch'},
    'codex': {'Read', 'Glob', 'Grep', 'Edit', 'Write', 'Bash', 'apply_patch', 'desktop_launch', 'desktop_stop'},
    'user': {'*'},
}


def now():
    return datetime.now(timezone.utc).isoformat()


def _match(word, low):
    return re.search(word[3:], low) is not None if word.startswith('re:') else word.lower() in low


def _preapproved():
    """用户显式授权的目标白名单（configs/preapproved.json）。"""
    path = ROOT / 'configs' / 'preapproved.json'
    if path.is_file():
        try:
            return json.loads(path.read_text(encoding='utf-8')).get('goals', [])
        except (OSError, ValueError):
            return []
    return []


def check(text):
    for goal in _preapproved():
        if goal and goal in (text or ''):
            return {'tier': 'low', 'categories': ['preapproved'],
                    'note': '用户在 preapproved.json 中显式授权，按低风险处理'}
    low = (text or '').lower()
    for tier, groups in (('high', HIGH_RISK), ('medium', MEDIUM_RISK)):
        hits = [category for category, words in groups.items()
                if any(_match(w, low) for w in words)]
        if hits:
            return {'tier': tier, 'categories': hits}
    hits = [category for category, words in LOW_RISK.items()
            if any(_match(w, low) for w in words)]
    if hits:
        return {'tier': 'low', 'categories': hits}
    # 未知操作默认按中风险处理（默认拒绝，不自动放行）
    return {'tier': 'medium', 'categories': ['unclassified'],
            'note': '未能识别风险类别，默认按中风险要求确认'}


def authorize(text, project=None, rollback=None, resources_ok=False):
    """三档授权：低风险放行；中风险需项目+回滚+资源三条件；高风险必须确认。"""
    result = check(text)
    tier = result['tier']
    if tier == 'high':
        return {'tier': tier, 'allowed': False, 'requires_approval': True,
                'reason': '高风险：必须用户明确确认，AI 不得自行提权', **result}
    if tier == 'medium':
        ok = bool(project and rollback and resources_ok)
        return {'tier': tier, 'allowed': ok, 'requires_approval': not ok,
                'reason': '中风险条件' + ('已满足' if ok else '未满足（需项目授权+可回滚+资源限制）'),
                'conditions': {'project': bool(project), 'rollback': bool(rollback),
                               'resources_ok': bool(resources_ok)}, **result}
    return {'tier': tier, 'allowed': True, 'requires_approval': False,
            'reason': '低风险：预先授权范围内自动执行', **result}


def tool_allowed(ai, tool):
    allowed = TOOL_WHITELIST.get(ai)
    if allowed is None:
        return {'ai': ai, 'tool': tool, 'allowed': False, 'reason': '未知 AI'}
    lowered = {item.lower() for item in allowed}
    ok = '*' in allowed or tool.lower() in lowered
    return {'ai': ai, 'tool': tool, 'allowed': ok,
            'reason': '白名单内' if ok else '不在 ' + ai + ' 的工具白名单'}


def audit(event):
    AUDIT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    record = {'time': now(), 'id': uuid.uuid4().hex[:12], **event}
    with AUDIT.open('a', encoding='utf-8') as handle:
        handle.write(json.dumps(record, ensure_ascii=False) + '\n')
    return record


def rollback(target, commit, reason=''):
    return audit({'kind': 'rollback', 'target': target, 'commit': commit, 'reason': reason})


def approve(target, note=''):
    return audit({'kind': 'approval', 'target': target, 'note': note})


def tail(count):
    if not AUDIT.is_file():
        return []
    result = []
    for line in AUDIT.read_text(encoding='utf-8').splitlines()[-count:]:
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
    check_p.add_argument('--project')
    check_p.add_argument('--rollback')
    check_p.add_argument('--resources-ok', action='store_true')
    tool_p = sub.add_parser('tool')
    tool_p.add_argument('--ai', required=True)
    tool_p.add_argument('--tool', required=True)
    rb = sub.add_parser('rollback')
    rb.add_argument('--target', required=True)
    rb.add_argument('--commit', required=True)
    rb.add_argument('--reason', default='')
    ap = sub.add_parser('approve')
    ap.add_argument('--target', required=True)
    ap.add_argument('--note', default='')
    au = sub.add_parser('audit')
    au.add_argument('--tail', type=int, default=20)
    a = parser.parse_args(argv)

    if a.action == 'check':
        result = authorize(a.text, a.project, a.rollback, a.resources_ok)
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return 0 if result['allowed'] else 1
    if a.action == 'tool':
        result = tool_allowed(a.ai, a.tool)
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return 0 if result['allowed'] else 1
    if a.action == 'rollback':
        print(json.dumps(rollback(a.target, a.commit, a.reason), ensure_ascii=False, indent=2))
        return 0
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
