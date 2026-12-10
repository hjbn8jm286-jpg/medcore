#!/usr/bin/env python3
"""E7 回归：allocate_slots 不得死循环；须在有限步内返回。"""
from __future__ import annotations
import time
import aos_projects

def test_allocate_slots_terminates():
    t0 = time.time()
    out = aos_projects.allocate_slots({"parallelism": 1, "allow_new_tasks": True})
    assert time.time() - t0 < 2.0, "allocate_slots too slow / possible hang"
    assert isinstance(out.get("by_project"), dict)
    assert int(out.get("total") or 0) >= 1
    # 所有席位之和不得超过 total
    assert sum(out["by_project"].values()) <= out["total"]
    print("PASS allocate_slots", out)

if __name__ == "__main__":
    test_allocate_slots_terminates()
