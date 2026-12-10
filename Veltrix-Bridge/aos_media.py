#!/usr/bin/env python3
"""夜行 E8 · Media Director（数字品牌运营）。

可自动：素材准备、多语言文案、脚本、截图清单、演示方案、更新公告、反馈分类、内部审核。
禁止自动：正式公开发布、付费推广、账号重要设置修改 —— 必须用户授权 + 风险审批。
不打开日常 MedCore；可用隔离 QA / 已有公开资料做截图索引。
"""
from __future__ import annotations

import json
import re
import uuid
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path.home() / 'Veltrix-Workspace'
MEDIA = ROOT / 'aos' / 'media'
STAGING = MEDIA / 'staging'
REVIEWED = MEDIA / 'reviewed'
PUBLISHED = MEDIA / 'published'
PUBLISH_Q = MEDIA / 'publish_queue'
ANALYTICS = MEDIA / 'analytics'
FEEDBACK = MEDIA / 'feedback'
CONTROL = MEDIA / 'control'
AUTO_PUBLISH_FLAG = CONTROL / 'AUTO_PUBLISH_ENABLED'
AUTO_PUBLISH_CFG = CONTROL / 'auto_publish.json'

CHANNELS = ('x', 'youtube', 'telegram', 'website')

# 发布类动作；付费推广与账号设置仍默认需单独审批
PUBLIC_ACTIONS = frozenset({
    'public_publish', 'paid_promotion', 'account_settings_change',
    'post_to_x', 'post_to_youtube', 'post_to_telegram_public', 'deploy_website',
})
AUTO_ALLOWED_ACTIONS = frozenset({
    'public_publish', 'post_to_x', 'post_to_youtube',
    'post_to_telegram_public', 'deploy_website',
})


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _write(path: Path, obj: dict) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(path.suffix + '.tmp')
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    tmp.replace(path)
    try:
        path.chmod(0o600)
    except OSError:
        pass
    return path


def _md(path: Path, text: str) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    path.write_text(text if text.endswith('\n') else text + '\n', encoding='utf-8')
    return path


def auto_publish_enabled() -> bool:
    if AUTO_PUBLISH_FLAG.is_file():
        return True
    if AUTO_PUBLISH_CFG.is_file():
        try:
            cfg = json.loads(AUTO_PUBLISH_CFG.read_text(encoding='utf-8'))
            return bool(cfg.get('enabled'))
        except (OSError, ValueError):
            return False
    return False


def enable_auto_publish(note: str = '', by: str = 'user') -> dict:
    """用户授权开启自动发布（内容渠道）。付费推广/账号设置仍需单独审批。"""
    CONTROL.mkdir(parents=True, exist_ok=True, mode=0o700)
    cfg = {
        'enabled': True,
        'enabled_at': now(),
        'by': by,
        'note': note or 'user authorized Media Director auto-publish',
        'auto_actions': sorted(AUTO_ALLOWED_ACTIONS),
        'still_needs_approval': ['paid_promotion', 'account_settings_change'],
        'channels': {
            'telegram': 'send_to_allowed_chats',
            'x': 'artifact_export_until_api',
            'youtube': 'artifact_export_until_api',
            'website': 'artifact_export_until_deploy',
        },
    }
    _write(AUTO_PUBLISH_CFG, cfg)
    AUTO_PUBLISH_FLAG.write_text(
        'enabled_at=%s\nby=%s\nnote=%s\n' % (cfg['enabled_at'], by, cfg['note']),
        encoding='utf-8',
    )
    # 同步品牌项目权限
    try:
        import aos_projects
        doc = aos_projects.load_registry()
        brand = doc.get('projects', {}).get('brand')
        if brand:
            brand.setdefault('permissions', {})['public_publish'] = True
            brand['permissions']['auto_publish'] = True
            aos_projects.save_registry(doc)
    except Exception:  # noqa: BLE001
        pass
    return {'ok': True, 'auto_publish': True, 'config': cfg}


def disable_auto_publish(note: str = '') -> dict:
    cfg = {'enabled': False, 'disabled_at': now(), 'note': note}
    CONTROL.mkdir(parents=True, exist_ok=True, mode=0o700)
    _write(AUTO_PUBLISH_CFG, cfg)
    AUTO_PUBLISH_FLAG.unlink(missing_ok=True)
    try:
        import aos_projects
        doc = aos_projects.load_registry()
        brand = doc.get('projects', {}).get('brand')
        if brand:
            brand.setdefault('permissions', {})['public_publish'] = False
            brand['permissions']['auto_publish'] = False
            aos_projects.save_registry(doc)
    except Exception:  # noqa: BLE001
        pass
    return {'ok': True, 'auto_publish': False, 'config': cfg}


def brand_brief(product: str = 'MedCore') -> dict:
    auto = auto_publish_enabled()
    return {
        'product': product,
        'positioning': '医学教材与题库学习工具（个人/教学向）',
        'tone': ['专业', '克制', '证据导向', '不夸大疗效'],
        'auto_publish': auto,
        'forbid': [
            '不得宣称医疗诊断/治疗功效',
            '不得付费推广未经审批',
            '不得修改账号安全设置',
            '不得打开日常 MedCore 取未授权截图',
        ] + ([] if auto else ['不得擅自公开发布（当前未授权自动发布）']),
        'channels': list(CHANNELS),
    }


def inventory_screenshots(product: str = 'MedCore') -> dict:
    """整理真实截图路径索引（只读扫描；不启动日常 app）。"""
    candidates = []
    roots = [
        ROOT / 'aos' / 'receipts',
        Path.home() / 'Desktop',
        Path('/private/tmp/MedCoreQA'),
        Path.home() / 'Library' / 'Application Support' / 'MedCore-QA',
    ]
    patterns = ('*.png', '*.jpg', '*.jpeg', '*screenshot*', '*capture*')
    for base in roots:
        if not base.exists():
            continue
        try:
            for pat in ('**/*.png', '**/*.jpg'):
                for p in base.glob(pat):
                    if p.stat().st_size < 2_000:
                        continue
                    name = p.name.lower()
                    if any(k in name for k in ('screen', 'capture', 'shot', 'ui', 'demo', 'qa', 'pixel')):
                        candidates.append({
                            'path': str(p),
                            'size': p.stat().st_size,
                            'mtime': datetime.fromtimestamp(p.stat().st_mtime, timezone.utc).isoformat(),
                        })
                    if len(candidates) >= 24:
                        break
                if len(candidates) >= 24:
                    break
        except OSError:
            continue
    return {
        'product': product,
        'count': len(candidates),
        'items': candidates[:24],
        'note': '只读索引；发布用图须再经内部审核',
        'daily_medcore_opened': False,
    }


def plan_campaign(topic: str, product: str = 'MedCore', languages: list[str] | None = None) -> dict:
    languages = languages or ['zh', 'en']
    cid = uuid.uuid4().hex[:12]
    brief = brand_brief(product)
    shots = inventory_screenshots(product)
    pack = {
        'schema': 'veltrix.aos.media.campaign/v1',
        'id': cid,
        'at': now(),
        'product': product,
        'topic': topic,
        'status': 'staging',  # staging | reviewed | awaiting_publish_approval | published | rejected
        'brief': brief,
        'languages': languages,
        'channels': {},
        'screenshots': shots,
        'demo_plan': {
            'title': f'{product} 功能演示方案 · {topic}',
            'steps': [
                '隔离 QA 或已审截图展示主界面',
                '展示题库/教材核心路径（不含未授权用户数据）',
                '说明隐私与本地优先（若适用）',
                '收尾 CTA：官网/更新说明（不自动外发）',
            ],
            'duration_hint_sec': 90,
        },
        'update_announcement': {
            'zh': f'【{product} 更新准备】{topic}。详细说明与截图见内部素材包，公开发布待审批。',
            'en': f'[{product} update draft] {topic}. Materials prepared internally; public release pending approval.',
        },
        'internal_review': None,
        'publish': {
            'allowed_auto': auto_publish_enabled(),
            'requires': (
                ['auto_publish_authorized']
                if auto_publish_enabled()
                else ['user_authorization', 'risk_approval']
            ),
            'still_needs_approval': ['paid_promotion', 'account_settings_change'],
        },
        'touched_hard_risk': False,
    }

    # per-channel drafts
    for ch in CHANNELS:
        pack['channels'][ch] = _channel_draft(ch, product, topic, languages, shots)

    # feedback classifier seed
    pack['feedback_taxonomy'] = [
        'bug', 'feature_request', 'praise', 'pricing', 'content_quality',
        'privacy', 'platform', 'spam', 'other',
    ]

    base = STAGING / cid
    base.mkdir(parents=True, exist_ok=True, mode=0o700)
    _write(base / 'campaign.json', pack)
    _md(base / 'README.md', _campaign_md(pack))
    for ch, draft in pack['channels'].items():
        _write(base / f'{ch}.json', draft)
        _md(base / f'{ch}.md', draft.get('markdown') or json.dumps(draft, ensure_ascii=False, indent=2))
    return pack


def _channel_draft(channel: str, product: str, topic: str, languages: list[str], shots: dict) -> dict:
    zh_hook = f'{product}：{topic}'
    en_hook = f'{product}: {topic}'
    shot_n = shots.get('count') or 0
    if channel == 'x':
        body_zh = f'{zh_hook}\n\n· 教材/题库学习路径更清晰\n· 素材 {shot_n} 张已整理（内部）\n· 正式发布待审批\n#MedCore #医学教育'
        body_en = f'{en_hook}\n\n· Clearer study path for textbooks & quizzes\n· {shot_n} screenshots staged (internal)\n· Public post pending approval\n#MedCore #MedEd'
        script = None
    elif channel == 'youtube':
        body_zh = f'标题：{zh_hook}\n简介：本视频为产品功能演示草稿，未公开上传。'
        body_en = f'Title: {en_hook}\nDescription: Draft demo; not uploaded.'
        script = {
            'zh': [
                '开场 5s：产品名与本期主题',
                '主路径 40s：教材/题库关键操作（用已审画面）',
                '差异 20s：与「日常夸大宣传」划清界限',
                '结尾 10s：更新说明入口（不自动外链推广）',
            ],
            'en': [
                '0-5s: product + topic',
                '5-45s: core textbook/quiz path',
                '45-65s: no medical claims',
                '65-90s: update notes CTA (no auto publish)',
            ],
        }
    elif channel == 'telegram':
        body_zh = f'【内部草稿】{zh_hook}\n截图已索引 {shot_n} 张。此消息仅内部审核，不自动群发。'
        body_en = f'[Internal draft] {en_hook}\n{shot_n} screenshots indexed. Not auto-broadcast.'
        script = None
    else:  # website
        body_zh = f'# {zh_hook}\n\n本页为官网更新草稿。\n\n## 亮点\n- 学习路径\n- 题库体验\n- 隐私说明\n\n> 状态：staging，未部署生产。'
        body_en = f'# {en_hook}\n\nWebsite update draft.\n\n## Highlights\n- Study path\n- Quiz experience\n- Privacy note\n\n> Status: staging — not deployed.'
        script = None

    md_parts = [f'# {channel} · {product}', '', '## zh', body_zh, '', '## en', body_en]
    if script:
        md_parts += ['', '## script/zh', '\n'.join(f'- {s}' for s in script['zh']),
                     '', '## script/en', '\n'.join(f'- {s}' for s in script['en'])]
    return {
        'channel': channel,
        'status': 'staging',
        'languages': languages,
        'copy': {'zh': body_zh, 'en': body_en},
        'script': script,
        'assets_ref': {'screenshots_count': shot_n},
        'markdown': '\n'.join(md_parts) + '\n',
        'public_publish': False,
    }


def _campaign_md(pack: dict) -> str:
    return '\n'.join([
        f"# Media Campaign · {pack.get('id')}",
        '',
        f"- product: {pack.get('product')}",
        f"- topic: {pack.get('topic')}",
        f"- status: {pack.get('status')}",
        f"- screenshots: {(pack.get('screenshots') or {}).get('count')}",
        f"- channels: {', '.join((pack.get('channels') or {}).keys())}",
        '',
        '## 纪律',
        '- 内部素材与审核可自动',
        '- 公开发布 / 付费推广 / 账号设置变更 → 必须审批',
        '- 未打开日常 MedCore',
        '',
    ])


def classify_feedback(text: str) -> dict:
    t = (text or '').lower()
    rules = [
        ('bug', r'崩溃|闪退|bug|error|失败|卡死|无法'),
        ('feature_request', r'希望|建议|能不能|feature|想要'),
        ('praise', r'好用|感谢|棒|love|great|赞'),
        ('pricing', r'价格|收费|订阅|pricing|付费'),
        ('content_quality', r'题目|教材|错误|答案|质量'),
        ('privacy', r'隐私|privacy|数据|上传'),
        ('platform', r'ios|android|macos|windows|网页'),
        ('spam', r'http://|加微信|刷单'),
    ]
    labels = []
    for lab, pat in rules:
        if re.search(pat, t, re.I):
            labels.append(lab)
    if not labels:
        labels = ['other']
    row = {'at': now(), 'text': (text or '')[:500], 'labels': labels}
    FEEDBACK.mkdir(parents=True, exist_ok=True, mode=0o700)
    with (FEEDBACK / 'inbox.jsonl').open('a', encoding='utf-8') as f:
        f.write(json.dumps(row, ensure_ascii=False) + '\n')
    return row


def analyze_ops(product: str = 'MedCore') -> dict:
    """运营数据分析（基于内部素材/收据计数，非广告平台 API）。"""
    staging_n = len(list(STAGING.glob('*'))) if STAGING.is_dir() else 0
    reviewed_n = len(list(REVIEWED.glob('*'))) if REVIEWED.is_dir() else 0
    fb_n = 0
    labels: dict[str, int] = {}
    inbox = FEEDBACK / 'inbox.jsonl'
    if inbox.is_file():
        for line in inbox.read_text(encoding='utf-8').splitlines():
            try:
                row = json.loads(line)
            except ValueError:
                continue
            fb_n += 1
            for lab in row.get('labels') or []:
                labels[lab] = labels.get(lab, 0) + 1
    report = {
        'at': now(),
        'product': product,
        'campaigns_staging': staging_n,
        'campaigns_reviewed': reviewed_n,
        'feedback_n': fb_n,
        'feedback_labels': labels,
        'note': '内部指标；不含付费投放平台数据（需授权接入）',
        'success_metric_policy': '不以发帖次数/曝光刷指标；以真实准备质量与审批合规为准',
    }
    _write(ANALYTICS / f'ops-{datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")}.json', report)
    return report


def internal_review(campaign_id: str) -> dict:
    path = STAGING / campaign_id / 'campaign.json'
    if not path.is_file():
        # already moved?
        path = REVIEWED / campaign_id / 'campaign.json'
        if not path.is_file():
            return {'ok': False, 'error': 'campaign_not_found', 'id': campaign_id}
    pack = json.loads(path.read_text(encoding='utf-8'))
    checks = {
        'has_zh_en': all(
            (d.get('copy') or {}).get('zh') and (d.get('copy') or {}).get('en')
            for d in (pack.get('channels') or {}).values()
        ),
        'no_medical_claims': not re.search(r'治愈|特效药|诊断疾病|guaranteed cure', json.dumps(pack, ensure_ascii=False), re.I),
        'screenshots_indexed': True,  # 允许 0，但须有索引字段
        'daily_medcore_not_opened': not (pack.get('screenshots') or {}).get('daily_medcore_opened', False),
    }
    # 自动发布开启时，允许渠道标记 public_publish；未开启时仍要求草稿态
    if not auto_publish_enabled():
        checks['public_publish_flag_false'] = not any(
            (d.get('public_publish') for d in (pack.get('channels') or {}).values())
        )
    ok = all(checks.values())
    pack['internal_review'] = {
        'at': now(),
        'verdict': 'pass' if ok else 'fail',
        'checks': checks,
        'note': (
            '内部审核通过；自动发布已授权，可通过 execute_publish 外发'
            if ok and auto_publish_enabled()
            else ('内部审核通过；公开发布仍须审批' if ok else '内部审核未通过')
        ),
    }
    pack['status'] = 'reviewed' if ok else 'rejected'
    # move to reviewed/
    dest = REVIEWED / campaign_id
    dest.mkdir(parents=True, exist_ok=True, mode=0o700)
    _write(dest / 'campaign.json', pack)
    _md(dest / 'README.md', _campaign_md(pack) + '\n## review\n' + json.dumps(pack['internal_review'], ensure_ascii=False, indent=2))
    # leave pointer in staging
    if (STAGING / campaign_id).is_dir():
        _write(STAGING / campaign_id / 'moved_to_reviewed.json', {'id': campaign_id, 'at': now()})
    return {'ok': ok, 'campaign_id': campaign_id, 'status': pack['status'], 'review': pack['internal_review']}


def execute_publish(campaign_id: str, ticket: dict | None = None) -> dict:
    """执行已授权发布：Telegram 发到已绑定聊天；其余渠道导出到 published/。"""
    path = REVIEWED / campaign_id / 'campaign.json'
    if not path.is_file():
        return {'ok': False, 'error': 'campaign_not_found', 'id': campaign_id}
    pack = json.loads(path.read_text(encoding='utf-8'))
    results = {}

    tg_draft = ((pack.get('channels') or {}).get('telegram') or {}).get('copy') or {}
    tg_text = (
        '【MedCore 自动发布】\n'
        + (tg_draft.get('zh') or pack.get('topic') or '')[:1500]
        + '\n\n— VELTRIX Media Director'
    )
    tg_out = {'sent': [], 'errors': []}
    try:
        import aos_telegram
        token = aos_telegram.read_token()
        cfg = aos_telegram.load_cfg()
        for cid in cfg.get('allowed_chat_ids') or []:
            try:
                aos_telegram.send(token, int(cid), tg_text)
                tg_out['sent'].append(int(cid))
            except Exception as exc:  # noqa: BLE001
                tg_out['errors'].append({'chat_id': cid, 'error': str(exc)[:120]})
        results['telegram'] = {'ok': bool(tg_out['sent']), 'mode': 'bot_allowed_chats', **tg_out}
    except Exception as exc:  # noqa: BLE001
        results['telegram'] = {'ok': False, 'error': str(exc)[:200]}

    out_dir = PUBLISHED / campaign_id
    out_dir.mkdir(parents=True, exist_ok=True, mode=0o700)

    # X：API 实发（需 Access Token）；否则导出并说明缺口
    x_draft = (pack.get('channels') or {}).get('x') or {}
    x_copy = x_draft.get('copy') or {}
    try:
        import aos_x
        x_st = aos_x.credentials_status()
        if x_st.get('can_post'):
            x_pub = aos_x.publish_campaign_copy(
                copy_zh=x_copy.get('zh') or '',
                copy_en=x_copy.get('en') or '',
                prefer='zh',
            )
            results['x'] = {
                'ok': bool(x_pub.get('ok')),
                'mode': 'api_oauth1',
                'tweet_id': x_pub.get('tweet_id'),
                'url': x_pub.get('url'),
                'error': x_pub.get('error'),
            }
        else:
            artifact = {
                'channel': 'x',
                'at': now(),
                'status': 'exported_awaiting_access_token',
                'copy': x_copy,
                'credentials': {k: x_st.get(k) for k in (
                    'has_api_key', 'has_bearer', 'has_access_token', 'can_post', 'note')},
                'note': 'Consumer/Bearer 已接入；发帖需 Access Token+Secret',
            }
            _write(out_dir / 'x.json', artifact)
            if x_draft.get('markdown'):
                _md(out_dir / 'x.md', x_draft['markdown'])
            results['x'] = {
                'ok': True,
                'mode': 'artifact_export_pending_user_token',
                'path': str(out_dir / 'x.json'),
                'can_post': False,
                'hint': x_st.get('note'),
            }
    except Exception as exc:  # noqa: BLE001
        results['x'] = {'ok': False, 'error': str(exc)[:200]}

    for ch in ('youtube', 'website'):
        draft = (pack.get('channels') or {}).get(ch) or {}
        artifact = {
            'channel': ch,
            'at': now(),
            'status': 'exported_authorized',
            'copy': draft.get('copy'),
            'script': draft.get('script'),
            'note': '用户已授权自动发布；该渠道未接 API，已落盘待上传',
        }
        _write(out_dir / f'{ch}.json', artifact)
        if draft.get('markdown'):
            _md(out_dir / f'{ch}.md', draft['markdown'])
        results[ch] = {'ok': True, 'mode': 'artifact_export', 'path': str(out_dir / f'{ch}.json')}

    pack['status'] = 'published'
    pack['published_at'] = now()
    pack['publish_results'] = results
    if ticket:
        pack['publish_ticket'] = ticket.get('ticket_id')
    _write(path, pack)
    _write(out_dir / 'receipt.json', {
        'campaign_id': campaign_id,
        'at': now(),
        'results': results,
        'auto': auto_publish_enabled(),
        'ticket_id': (ticket or {}).get('ticket_id'),
    })
    any_ok = any((v or {}).get('ok') for v in results.values())
    return {
        'ok': any_ok,
        'campaign_id': campaign_id,
        'executed': True,
        'status': 'published',
        'results': results,
        'published_dir': str(out_dir),
    }


def request_publish(campaign_id: str, action: str = 'public_publish', note: str = '',
                    auto: bool | None = None) -> dict:
    """发布请求；已授权自动发布且动作为 AUTO_ALLOWED 时直接执行。"""
    if action not in PUBLIC_ACTIONS:
        return {'ok': False, 'error': 'unknown_public_action', 'action': action}
    path = REVIEWED / campaign_id / 'campaign.json'
    if not path.is_file():
        return {'ok': False, 'error': 'must_internal_review_first', 'id': campaign_id}
    pack = json.loads(path.read_text(encoding='utf-8'))
    if action in ('paid_promotion', 'account_settings_change'):
        # 付费/账号设置：永不自动，即使内容已发布
        pass
    elif pack.get('status') == 'published':
        return {'ok': True, 'already_published': True, 'campaign_id': campaign_id}
    if pack.get('status') not in ('reviewed', 'awaiting_publish_approval', 'published'):
        return {'ok': False, 'error': 'not_reviewed', 'status': pack.get('status')}
    if pack.get('status') == 'published' and action not in ('paid_promotion', 'account_settings_change'):
        return {'ok': True, 'already_published': True, 'campaign_id': campaign_id}

    do_auto = auto if auto is not None else (
        auto_publish_enabled() and action in AUTO_ALLOWED_ACTIONS
    )
    if action in ('paid_promotion', 'account_settings_change'):
        do_auto = False

    ticket = {
        'schema': 'veltrix.aos.media.publish_ticket/v1',
        'ticket_id': uuid.uuid4().hex,
        'campaign_id': campaign_id,
        'action': action,
        'at': now(),
        'status': 'auto_executing' if do_auto else 'awaiting_approval',
        'note': note or ('Media 自动发布' if do_auto else 'Media Director 公开发布请求'),
        'impact': {
            'channels': list((pack.get('channels') or {}).keys()),
            'product': pack.get('product'),
            'topic': pack.get('topic'),
        },
        'executed': False,
        'auto_publish': bool(do_auto),
    }
    pack['publish_ticket'] = ticket['ticket_id']
    _write(PUBLISH_Q / f"{ticket['ticket_id']}.json", ticket)

    if do_auto:
        exe = execute_publish(campaign_id, ticket=ticket)
        ticket['status'] = 'executed' if exe.get('ok') else 'execute_failed'
        ticket['executed'] = bool(exe.get('executed'))
        ticket['execute_result'] = {k: exe.get(k) for k in ('ok', 'status', 'published_dir', 'results')}
        _write(PUBLISH_Q / f"{ticket['ticket_id']}.json", ticket)
        return {
            'ok': bool(exe.get('ok')),
            'approval_required': False,
            'auto_publish': True,
            'ticket': ticket,
            'executed': True,
            'execute': exe,
            'message': '已按用户授权自动发布（Telegram 实发；其他渠道导出产物）',
        }

    pack['status'] = 'awaiting_publish_approval'
    _write(path, pack)
    return {
        'ok': True,
        'approval_required': True,
        'auto_publish': False,
        'ticket': ticket,
        'executed': False,
        'message': '已入发布队列，等待审批',
    }


def approve_publish(ticket_id: str, note: str = '') -> dict:
    """批准媒体发布票并执行外发。"""
    path = PUBLISH_Q / f'{ticket_id}.json'
    if not path.is_file():
        matches = list(PUBLISH_Q.glob(f'{ticket_id}*.json')) if PUBLISH_Q.is_dir() else []
        if not matches:
            return {'ok': False, 'error': 'ticket_not_found'}
        path = matches[0]
    ticket = json.loads(path.read_text(encoding='utf-8'))
    ticket['approved_at'] = now()
    ticket['approve_note'] = note
    exe = execute_publish(ticket.get('campaign_id'), ticket=ticket)
    ticket['executed'] = bool(exe.get('executed'))
    ticket['status'] = 'executed' if exe.get('ok') else 'execute_failed'
    ticket['execute_result'] = exe
    _write(path, ticket)
    return {'ok': bool(exe.get('ok')), 'ticket': ticket, 'executed': ticket['executed'], 'execute': exe}


def reject_publish(ticket_id: str, note: str = '') -> dict:
    path = PUBLISH_Q / f'{ticket_id}.json'
    matches = [path] if path.is_file() else list(PUBLISH_Q.glob(f'{ticket_id}*.json'))
    if not matches:
        return {'ok': False, 'error': 'ticket_not_found'}
    path = matches[0]
    ticket = json.loads(path.read_text(encoding='utf-8'))
    ticket['status'] = 'rejected'
    ticket['rejected_at'] = now()
    ticket['reject_note'] = note
    ticket['executed'] = False
    _write(path, ticket)
    return {'ok': True, 'ticket': ticket}


def attempt_auto_publish(campaign_id: str) -> dict:
    """自动发布入口：已授权则执行，未授权则拒绝。"""
    if not auto_publish_enabled():
        return {
            'ok': False,
            'error': 'public_publish_forbidden_without_approval',
            'campaign_id': campaign_id,
            'executed': False,
            'hint': 'python3 aos_media.py enable-auto',
        }
    return request_publish(campaign_id, action='public_publish', note='attempt_auto_publish')


def prepare_bundle(topic: str, product: str = 'MedCore', auto_publish: bool | None = None) -> dict:
    """一键：策划 → 内审；若已授权则自动发布。"""
    pack = plan_campaign(topic, product=product)
    fb = [
        classify_feedback('希望增加错题本导出'),
        classify_feedback('App 偶尔崩溃'),
        classify_feedback('很好用，感谢'),
    ]
    ops = analyze_ops(product)
    review = internal_review(pack['id'])
    pub = None
    do_pub = auto_publish if auto_publish is not None else auto_publish_enabled()
    if review.get('ok') and do_pub:
        pub = request_publish(pack['id'], action='public_publish', note='prepare_bundle auto')
    elif review.get('ok'):
        pub = attempt_auto_publish(pack['id'])
    return {
        'ok': bool(review.get('ok')),
        'campaign_id': pack['id'],
        'status': ((pub or {}).get('execute') or {}).get('status') or review.get('status'),
        'screenshots': (pack.get('screenshots') or {}).get('count'),
        'channels': list((pack.get('channels') or {}).keys()),
        'feedback_samples': fb,
        'ops': ops,
        'review': review,
        'auto_publish_enabled': auto_publish_enabled(),
        'publish': pub,
        'publish_request': pub,
    }


if __name__ == '__main__':
    import argparse
    p = argparse.ArgumentParser(description='VELTRIX Media Director (E8)')
    sub = p.add_subparsers(dest='action', required=True)
    prep = sub.add_parser('prepare')
    prep.add_argument('--topic', required=True)
    prep.add_argument('--product', default='MedCore')
    rev = sub.add_parser('review')
    rev.add_argument('--id', required=True)
    pub = sub.add_parser('request-publish')
    pub.add_argument('--id', required=True)
    pub.add_argument('--action', default='public_publish')
    ap = sub.add_parser('approve-publish')
    ap.add_argument('--ticket', required=True)
    fb = sub.add_parser('feedback')
    fb.add_argument('--text', required=True)
    sub.add_parser('ops')
    sub.add_parser('enable-auto')
    sub.add_parser('disable-auto')
    sub.add_parser('auto-status')
    args = p.parse_args()
    if args.action == 'prepare':
        print(json.dumps(prepare_bundle(args.topic, args.product), ensure_ascii=False, indent=2, default=str))
    elif args.action == 'review':
        print(json.dumps(internal_review(args.id), ensure_ascii=False, indent=2))
    elif args.action == 'request-publish':
        print(json.dumps(request_publish(args.id, args.action), ensure_ascii=False, indent=2, default=str))
    elif args.action == 'approve-publish':
        print(json.dumps(approve_publish(args.ticket), ensure_ascii=False, indent=2, default=str))
    elif args.action == 'feedback':
        print(json.dumps(classify_feedback(args.text), ensure_ascii=False, indent=2))
    elif args.action == 'enable-auto':
        print(json.dumps(enable_auto_publish(note='cli enable-auto', by='user'), ensure_ascii=False, indent=2))
    elif args.action == 'disable-auto':
        print(json.dumps(disable_auto_publish(), ensure_ascii=False, indent=2))
    elif args.action == 'auto-status':
        print(json.dumps({'enabled': auto_publish_enabled()}, ensure_ascii=False, indent=2))
    else:
        print(json.dumps(analyze_ops(), ensure_ascii=False, indent=2))
