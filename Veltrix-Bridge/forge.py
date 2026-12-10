#!/usr/bin/env python3
"""VELTRIX Forge —— 多轮工具循环（工具白名单 + Shield 闸门 + Search 上下文）。

协议：AI 每轮只输出一个 JSON：
  {"tool": "read", "args": {"path": "..."}}
  {"final": "最终回答"}
工具：read / glob / grep / search（全部为只读，经 policy.tool_allowed 白名单校验）。

CLI：
  forge.py run --objective "..." [--ai deepseek] [--max-turns 6]
"""
import argparse
import json
import re
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE))
import ai_hub as hub
import memory
import policy
import search as search_mod

TOOLS = ('read', 'glob', 'grep', 'search')
PROMPT = """你是 VELTRIX Forge 执行代理。目标：{objective}

严格遵守：每轮只输出一个 JSON 对象，禁止输出任何解释、推理、markdown 或多余文字。
**不要重复已执行过的工具调用**；信息足够时立即输出 final，不要拖延。
示例：
{{"tool":"grep","args":{{"pattern":"gate"}}}}
信息足够时：
{{"final":"最终回答"}}

可用工具：read(path) / glob(pattern) / grep(pattern) / search(query)
上下文：{context}
历史：{history}
"""


def _read(path):
    target = Path(path)
    if not target.is_file():
        return {'error': '文件不存在：' + str(path)}
    return {'file': str(target),
            'text': target.read_text(encoding='utf-8', errors='ignore')[:4000]}


def _glob(pattern):
    root = Path.home() / 'Documents/ChatGPT/MedCore'
    return {'pattern': pattern, 'files': [str(p) for p in root.rglob(pattern)][:50]}


def _grep(pattern):
    return {'pattern': pattern, 'hits': search_mod.find(pattern, str(BASE), limit=20)}


def _search(query):
    return search_mod.context(query, str(BASE))


TOOL_FUNCS = {'read': _read, 'glob': _glob, 'grep': _grep, 'search': _search}


def _clean(text):
    """去掉 DSH 启动日志等噪声行，保留 AI 的有效输出。"""
    lines = []
    for line in (text or '').splitlines():
        if line.startswith('[llm-') or line.startswith('dsh: '):
            continue
        lines.append(line)
    return '\n'.join(lines).strip()


def _extract_json(text):
    """提取有效 JSON：扫描所有花括号块，优先取最后一个含 tool/final 的对象（兼容推理文本）。"""
    blocks = []
    depth = 0
    start = None
    for index, char in enumerate(text or ''):
        if char == '{':
            if depth == 0:
                start = index
            depth += 1
        elif char == '}' and depth > 0:
            depth -= 1
            if depth == 0 and start is not None:
                blocks.append(text[start:index + 1])
                start = None
    parsed = []
    for block in blocks:
        try:
            obj = json.loads(block)
        except ValueError:
            continue
        if isinstance(obj, dict) and ('tool' in obj or 'final' in obj):
            parsed.append(obj)
    return parsed[-1] if parsed else None


TOOL_HEAVY = ('读取', '找到', '搜索', 'grep', 'read', '查看', '文件', '代码', '定位', '查找', '扫描')


def choose_ai(objective):
    """按任务类型选模型：工具密集型→Claude（JSON 协议稳定），纯分析→DeepSeek。"""
    text = (objective or '').lower()
    if any(word.lower() in text for word in TOOL_HEAVY):
        return 'claude'
    return 'deepseek'


def run(objective, ai='auto', max_turns=6, timeout=120):
    if ai == 'auto':
        ai = choose_ai(objective)
    ctx = search_mod.context(objective[:60], str(BASE))
    context_text = json.dumps({'symbols': ctx['symbols'][:5], 'files': ctx['files'][:5],
                               'memory': ctx['memory'][:5]}, ensure_ascii=False)[:2500]
    history = []
    final = None
    turns = []
    for turn in range(max_turns):
        prompt = PROMPT.format(objective=objective, context=context_text,
                               history=json.dumps(history[-4:], ensure_ascii=False)[:2500])
        task = hub.new_adapter_task(ai, prompt, [], mode='read-only', timeout=timeout)
        result = hub.run_adapter_task(task)
        if result['status'] != 'completed':
            return {'status': 'failed', 'turn': turn, 'error': result['error'],
                    'provider': result['provider'], 'turns': turns}
        text = _clean(result['output'])
        payload = _extract_json(text)
        if payload is None:
            # 无 JSON：按目标要求重试一次，明确只允许 JSON
            retry_prompt = prompt + '\n你上一轮没有输出 JSON。请只输出一个 JSON 对象（{"tool": ...} 或 {"final": ...}）。'
            retry_task = hub.new_adapter_task(ai, retry_prompt, [], mode='read-only', timeout=timeout)
            retry_result = hub.run_adapter_task(retry_task)
            if retry_result['status'] == 'completed':
                payload = _extract_json(_clean(retry_result['output']))
            if payload is None:
                final = text[:3000]
                turns.append({'turn': turn, 'kind': 'final', 'text': final[:200]})
                break
        if 'final' in payload:
            final = str(payload['final'])[:3000]
            turns.append({'turn': turn, 'kind': 'final', 'text': final[:200]})
            break
        tool = payload.get('tool')
        args = payload.get('args') or {}
        if tool not in TOOLS:
            history.append({'tool': tool, 'error': '未知工具'})
            turns.append({'turn': turn, 'kind': 'tool', 'tool': tool, 'error': '未知'})
            continue
        check = policy.tool_allowed(ai, tool)
        if not check['allowed']:
            history.append({'tool': tool, 'error': 'Shield 拒绝：' + check['reason']})
            turns.append({'turn': turn, 'kind': 'tool', 'tool': tool, 'allowed': False})
            continue
        try:
            result_data = TOOL_FUNCS[tool](args.get('path') or args.get('pattern') or args.get('query') or '')
        except (OSError, ValueError) as exc:
            result_data = {'error': str(exc)}
        history.append({'tool': tool, 'args': args, 'result': result_data})
        turns.append({'turn': turn, 'kind': 'tool', 'tool': tool, 'allowed': True})
    status = 'completed' if final else 'max_turns'
    record = {'objective': objective, 'status': status, 'final': final, 'turns': turns,
              'context': {'symbols': len(ctx['symbols']), 'files': len(ctx['files']),
                          'memory': len(ctx['memory'])}}
    try:
        memory.add('progress', 'Forge 执行：' + objective + ' → ' + (final or '(未收敛)')[:200],
                   project='veltrix', source='system')
    except (OSError, ValueError):
        pass
    return record


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    run_p = sub.add_parser('run')
    run_p.add_argument('--objective', required=True)
    run_p.add_argument('--ai', default='auto')
    run_p.add_argument('--max-turns', type=int, default=6)
    run_p.add_argument('--timeout', type=int, default=120)
    a = parser.parse_args(argv)
    if a.action == 'run':
        result = run(a.objective, a.ai, a.max_turns, a.timeout)
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return 0 if result['status'] == 'completed' else 1


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(2)
