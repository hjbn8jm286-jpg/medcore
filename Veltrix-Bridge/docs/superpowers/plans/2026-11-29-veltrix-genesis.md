# VELTRIX GENESIS Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** 深度融合与精炼现有 VELTRIX，P0 Telegram 极致可用，建立能力账本与生产力指标，保护 MATRIX 110。

**Architecture:** 新增 `aos_genesis.py` 作为普查/指标/故障分类门面；不另起调度器。Telegram 继续走 `aos_telegram` → `aos_nexus` → Liberty。能力状态写入 `~/Veltrix-Workspace/aos/genesis/`。

**Tech Stack:** Python 3.9、现有 Veltrix-Bridge、Telegram poller runtime 同步。

---

### Task 1: Genesis 门面 + 能力账本骨架

**Files:**
- Create: `aos_genesis.py`
- Create: runtime ledger under `~/Veltrix-Workspace/aos/genesis/`

**Steps:** 实现 census 扫描、状态枚举、ledger 读写、receipt；同步 runtime。

### Task 2: P0 Telegram 闲聊/失败分类

**Files:**
- Modify: `aos_liberty_semantic.py`, `aos_nexus.py`, `aos_telegram.py`

**Steps:** 闲聊不进 Goal；失败五类中文分流；验收用例。

### Task 3: G13 生产力指标骨架

**Files:**
- Modify: `aos_genesis.py`（metrics）

**Steps:** 定义计算方式字段；从现有 traces/goals/receipts 采样真实数（缺失则标 `insufficient_evidence`）。

### Task 4: P1 MATRIX 110 保护点

**Files:**
- Evidence only unless regression fails

**Steps:** `run_matrix(max_remote_exec=0)` 诚实回归；记录 hist。

### Task 5: 交付证据包

**Files:**
- `~/Veltrix-Workspace/aos/receipts/genesis/`

**Steps:** 汇总代码变更、NL 实测、账本、未决问题。
