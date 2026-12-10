# VELTRIXOS 内核（vosd）· 设计与运维

版本 0.1.0 · 对应 `vos_kernel.py` + `vos_queue.py` · 运行副本在 `~/Veltrix-Workspace/runtime/`

---

## 1. 定位

VELTRIX 现有三层：

| 层 | 文件 | 职责 |
|---|---|---|
| 认知层 / 外壳 | `vos.py` | 面板、命令模式、Web 状态（自己注明「不是内核」） |
| 编排层 | `tri_scheduler.py` / `tri_workflow.py` | 一次性计划：建 DAG、并发跑步骤、写回执 |
| 引擎层 | `ai_hub.py` / `tri_ai.py` | Provider 适配器、任务记录、优先级接管 |

**缺的是常驻内核**：队列、工作线程、健康熔断、稳定 API、崩溃恢复、服务化。
`vos_kernel.py` 补的就是这一层，它**不重写 Provider**，执行时一律回调 `tri_ai`（→ `ai_hub`）。

```
            ┌──────────────── 外壳（vos.py / Web / 脚本）────────────────┐
            │  只读心跳与队列快照，或调用 HTTP API                        │
            └───────────────▲───────────────────────────┬───────────────┘
                            │ kernel.json / state.json  │ POST /jobs
            ┌───────────────┴───────────────────────────▼───────────────┐
            │                     VELTRIXOS 内核 (vosd)                  │
            │  Queue(持久)   Worker×N   Health(熔断)   HTTP API  心跳     │
            └───────────────┬───────────────────────────┬───────────────┘
                            │ kind=provider             │ kind=command
                    tri_ai → ai_hub（现有适配器）       subprocess（运维/测试）
```

## 2. 任务模型

```json
{
  "id": "hex32", "kind": "provider|command", "state": "pending|running|completed|failed|cancelled",
  "priority": 5, "provider": "deepseek", "objective": "...", "command": "echo hi",
  "files": [], "mode": "read-only|workspace-write", "timeout": 300,
  "needs": ["<job-id>"], "dedupe_key": "", "project": "",
  "attempts": 0, "max_attempts": 3, "next_run_at": 0,
  "created_at": 0, "started_at": 0, "finished_at": 0, "worker": "",
  "exit_code": 0, "output": "tail 8KB", "error": "", "meta": {}
}
```

规则：
- **优先级**高者先跑，同级按创建时间（FIFO）；
- **依赖** `needs` 全部 `completed` 才可领取（对齐 `tri_scheduler` 的步骤依赖语义）；
- **重试** 失败后 `attempts++`，退避 `min(300s, 2^attempts × 5s)`，超 `max_attempts` 判 `failed`；
- **去重** `dedupe_key` 命中活跃任务时直接复用，不重复入队；
- **熔断** 同一 Provider 连续失败 ≥2 次进入冷却（30s 起，指数到 600s），冷却期内该 Provider 的任务不执行、留队等待。

## 3. 存储（单写者）

目录：`$VELTRIX_HOME/reports/tri-ai/vos/`（默认 `~/Veltrix-Workspace`）

| 文件 | 作用 |
|---|---|
| `state.json` | 唯一权威状态，**原子替换**写入（`os.replace`），权限 600 |
| `journal.jsonl` | 只追加审计：submit/ingest/claim/complete/retry/fail/cancel/pause/recover |
| `inbox/<id>.json` | 跨进程投递口：任何脚本写这里，由内核 ingest（避免多进程抢写状态） |
| `kernel.json` | 心跳：pid/host/port/uptime/stats，供外壳与监控读取 |
| `kernel.lock` | 单实例锁：`O_EXCL` 建文件 + PID 存活检测（不依赖 fcntl/msvcrt） |

**为什么有 inbox**：内核独占 `state.json` 的写权。CLI/脚本投递只写 `inbox/`，
内核每轮 ingest 并入状态。这样多进程、崩溃重启、断电都不会把队列写坏。

## 4. 本地 API（127.0.0.1:8802，端口占用自动顺延）

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/health` | 存活、版本、队列统计、Provider 健康 |
| GET | `/jobs?state=pending&limit=50` | 任务列表 |
| GET | `/jobs/<id>` | 单任务 |
| POST | `/jobs` | 提交（字段同任务模型） |
| POST | `/pause` / `/resume` | 暂停/恢复调度（不杀正在跑的） |
| POST | `/jobs/<id>/cancel` | 取消未完成任务 |
| GET | `/metrics` | Prometheus 文本格式 |

## 5. 命令

```bash
vosd serve [--workers 2] [--port 8802]        # 前台常驻（Ctrl+C 优雅退出）
vosd submit --kind command --command "echo hi" --priority 8
vosd submit --kind provider --provider deepseek --objective "审查 X" --file a.py --mode read-only
vosd ps | status | pause | resume | cancel --id <id>
vosd install-service [--load] | uninstall-service
```

`submit` 走 inbox 投递；内核没起也没关系，任务会留在 inbox，内核启动时接管。

## 6. 服务化（三平台，不绑死宿主）

`install-service` 会先把内核同步到 `$VELTRIX_HOME/runtime/` 再注册服务：

| 平台 | 产物 | 说明 |
|---|---|---|
| macOS | `~/Library/LaunchAgents/local.veltrix.vosd.plist` | KeepAlive；`--load` 立即生效 |
| Linux | `~/.config/systemd/user/veltrixos.service` | `Restart=always` |
| Windows | `$VELTRIX_HOME/configs/vosd-task.xml` | 计划任务，登录触发 + 失败重试 |

> macOS 注意：launchd 进程读不了 `~/Documents`（TCC 保护），所以服务必须从
> `~/Veltrix-Workspace/runtime/` 启动 —— 与现有 `vos web` 服务同一做法。
> 解释器优先用 `/usr/bin/python3`（内核只用标准库），避免绑死某个私有运行时。

## 7. 运维

```bash
tail -f ~/Veltrix-Workspace/logs/vosd.log      # 内核日志
cat ~/Veltrix-Workspace/reports/tri-ai/vos/journal.jsonl | tail -20   # 审计
vosd status                                     # 含心跳与队列统计
vosd pause / vosd resume                        # 停增量、不打断在跑的
```

崩溃恢复：进程重启时 `recover()` 把所有 `running` 任务退回 `pending`（worker 已死），
`inbox/` 里未消费的投递一并接回。任务不会丢，只会重跑（幂等性由任务本身保证）。

## 8. 测试

```bash
cd ~/Documents/ChatGPT/MedCore/Veltrix-Bridge
python3 -m unittest discover -s tests -v
```

覆盖：持久化、去重、依赖门控、重试退避、暂停、崩溃恢复、命令执行、
失败重试、单实例锁、HTTP API、inbox 投递（内核未起时投、起来后自动执行）。

## 9. 路线图

1. **节点健康联网**：把 `pool.py`/`node_status()` 纳入定期探测，节点下线自动摘除；
2. **Provider 能力声明**：把 `ai_hub` 的 adapter 元数据（路由/额度/并发）暴露成注册表，
   内核按能力路由，而不是写死 provider 名；
3. **多机 leader**：`kernel.lock` 升级为租约（lease），跨机器只允许一个活跃内核；
4. **任务幂等键**：`dedupe_key` 之外的 `idempotency_key`，供外部重试安全复用；
5. **接通 `tri_scheduler`**：把一次 scheduler run 作为父任务 + 子步骤任务，统一视图。
