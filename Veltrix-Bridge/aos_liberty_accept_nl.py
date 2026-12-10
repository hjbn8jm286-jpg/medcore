#!/usr/bin/env python3
"""LIBERTY L1 自然语言意图验收（启发式路径，不冒充 AI 全过）。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
OUT = ROOT / 'aos' / 'receipts' / 'liberty' / f"NL-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json"

SAMPLES = [
    ('你们今天都干啥了？', 'progress'),
    ('让他们继续干。', 'continue'),
    ('看看还有什么值得优化的。', 'suggestions'),
    ('让 Codex 接手刚才 Cursor 的工作。', 'handoff'),
    ('这个功能不是已经有了吗？', 'features'),
    ('你们三个商量一下，给我最好的方案。', 'collab'),
    ('把整个架构重新优化一下。', 'titan'),
    ('简单说。', 'report_depth'),
    ('详细讲讲。', 'report_depth'),
    ('给我完整技术报告。', 'report_depth'),
    ('只告诉我结果。', 'report_depth'),
    ('打开菜单', 'menu'),
    ('切换到 F3', 'freedom'),
    ('恢复自主', 'resume_auto'),
    ('暂停全部自主', 'pause'),
    ('完成以后告诉我。', 'notify_on_done'),
    ('Cursor 在干什么？', 'ai_status'),
    ('八个节点怎么样', 'nodes'),
    ('检查一下电脑', 'health'),
    ('有哪些待审批', 'approve'),
    ('批准', 'approve'),
    ('拒绝这个', 'approve'),
    ('继续昨天的工作', 'continue'),
    ('今天 MedCore 开发得怎么样了', 'progress'),
    ('帮我做一个登录页', 'goal'),
    ('开展隔离实验', 'explore'),
    ('自由度多少', 'freedom'),
    ('切换到 F5', 'freedom'),
    ('战略报告', 'report_depth'),
    ('最新成果', 'results'),
    ('有哪些项目', 'projects'),
    ('共享记忆里我的要求', 'memory'),
    ('主动巡检一下', 'sentinel'),
    ('晨报', 'sentinel'),
    ('你现在能帮我做什么', 'help'),
    ('好的继续', 'continue'),
    ('嗯', 'clarify'),  # 无对话上下文时不应硬猜为 continue
    ('DeepSeek 看一下日志质量', 'goal'),
    ('fix the architecture', 'titan'),
    ('what are they doing today', 'progress'),
    ('let Codex take over', 'handoff'),
    ('show pending approvals', 'approve'),
    ('pause all autonomous', 'pause'),
    ('switch to F2', 'freedom'),
    ('optimize the workflow', 'suggestions'),
    ('MedCore 还有什么没做完', 'progress'),
    ('别重复开发', 'features'),
    ('三个 AI 联合解决', 'titan'),
    ('工作台', 'menu'),
    ('给我一句话总结', 'report_depth'),
]


def main() -> dict:
    from aos_liberty_nl import classify
    from aos_nexus import handle_nl
    marks = []
    for text, expect in SAMPLES:
        c = classify(text, chat_id='accept-nl', prefer_ai=False)
        ok = c.get('intent') == expect
        # approve 族：approve/approval_nl 都可
        if expect == 'approve' and c.get('intent') in ('approve', 'approval_nl'):
            ok = True
        if expect == 'menu' and c.get('intent') in ('menu', 'help'):
            ok = True
        if expect == 'goal' and c.get('intent') in ('goal', 'new_task'):
            ok = True
        marks.append({'text': text, 'expect': expect, 'got': c.get('intent'),
                      'confidence': c.get('confidence'), 'ok': ok, 'via': c.get('via')})
        print(('PASS' if ok else 'FAIL'), expect, '<-', c.get('intent'), '|', text[:40])

    # smoke handle_nl for a few
    smoke = []
    for text in ('你们今天都干啥了？', '打开菜单', '切换到 F5'):
        r = handle_nl(text, source='accept', chat_id='accept-nl')
        smoke.append({'text': text, 'intent': r.get('intent'), 'has_reply': bool(r.get('reply')),
                      'ok': bool(r.get('reply'))})
        print('SMOKE', text, r.get('intent'), bool(r.get('reply')))

    report = {
        'at': datetime.now(timezone.utc).isoformat(),
        'n': len(marks),
        'passed': sum(1 for m in marks if m['ok']),
        'failed': sum(1 for m in marks if not m['ok']),
        'marks': marks,
        'smoke': smoke,
        'note': 'prefer_ai=False 启发式路径；DeepSeek 语义为增强层',
    }
    OUT.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    OUT.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print('REPORT', OUT, report['passed'], '/', report['n'])
    return report


if __name__ == '__main__':
    r = main()
    raise SystemExit(0 if r['failed'] == 0 else 1)
