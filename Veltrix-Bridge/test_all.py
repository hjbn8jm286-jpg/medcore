#!/usr/bin/env python3
"""VELTRIX 全系统回归 —— 一次跑完 Phase 1~7 的验收，输出总账。

用法：
  python3 test_all.py            # 全跑（含 AI 调用，可能 15-25 分钟）
  python3 test_all.py --quick    # 只跑不依赖 AI 的快速项（Phase 5/6 的部分）

退出码：全部通过 0，否则 1。
"""
import subprocess
import sys
import time
from pathlib import Path

BASE = Path(__file__).resolve().parent

TESTS = [
    ('Phase 1 Flow/Memory/Shield', 'test_phase1.py'),
    ('Phase 2 Lab/Search', 'test_phase2.py'),
    ('Phase 3 Forge/Cloud/资源', 'test_phase3.py'),
    ('Phase 4 审批/网络', 'test_phase4.py'),
    ('Phase 5 通道加固', 'test_phase5.py'),
    ('Phase 6 全系统整合', 'test_phase6.py'),
    ('Phase 7 资源与配额', 'test_phase7.py'),
    ('Phase 8 配额与调度', 'test_phase8.py'),
    ('Phase 9 维护与清理', 'test_phase9.py'),
    ('Phase 10 一键执行', 'test_phase10.py'),
    ('Phase 11 UI+批量', 'test_phase11.py'),
    ('V5 Alpha 目标管理', 'test_phase12.py'),
    ('V5 RC 门禁与接口', 'test_phase13.py'),
    ('V5.1 七系统融合', 'test_phase14.py'),
]


def main(argv=None):
    quick = '--quick' in (argv or [])
    rows = []
    started = time.time()
    for name, script in TESTS:
        path = BASE / script
        if not path.is_file():
            rows.append((name, 'MISSING', 0.0, ''))
            continue
        begin = time.time()
        result = subprocess.run([sys.executable, str(path)], capture_output=True,
                                text=True, timeout=2400)
        duration = time.time() - begin
        status = 'PASS' if result.returncode == 0 else 'FAIL'
        tail = (result.stdout.strip().splitlines() or [''])[0][:60]
        rows.append((name, status, duration, tail))

    total = len(rows)
    passed = sum(1 for row in rows if row[1] == 'PASS')
    print('=' * 64)
    print('VELTRIX 全系统回归')
    print('=' * 64)
    for name, status, duration, tail in rows:
        mark = '✅' if status == 'PASS' else ('❌' if status == 'FAIL' else '⚠️')
        print(mark + ' ' + name.ljust(28) + status.ljust(8) + ('%5.0fs' % duration) + '  ' + tail)
    print('-' * 64)
    print('合计：' + str(passed) + ' / ' + str(total) + ' 通过，用时 ' + ('%.0f' % (time.time() - started)) + 's')
    return 0 if passed == total else 1


if __name__ == '__main__':
    try:
        raise SystemExit(main(sys.argv[1:]))
    except (OSError, subprocess.SubprocessError) as exc:
        print(str(exc), file=sys.stderr)
        raise SystemExit(2)
