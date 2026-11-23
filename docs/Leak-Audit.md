# 资源生命周期审计（A5）

2026-11-23。范围：`Sources/` 下全部 Swift 代码，重点是长生命周期 `Task`、文件句柄、进程、
通知观察者与缓存驻留。结论先行：**没有发现系统性泄漏**，代码在并发纪律上明显好于同类项目；
已把可自动化的部分固化成门禁，无法自动化的部分列为发布前的人工项。

## 静态审计结果

| 模式 | 实例 | 结论 |
|---|---|---|
| `.task { }` 修饰符（随视图消失自动取消） | 15 | ✅ 主力模式 |
| `onAppear { Task { … } }`（不随消失取消） | **0** | ✅ 未见反模式 |
| `while !Task.isCancelled` / `while true` 常驻循环 | 6 | ✅ 全部位于 `.task { }` 内，循环体有 `checkCancellation` 或 `Task.sleep` |
| `NotificationCenter.addObserver` | 2 | ✅ 均由 `defer` 或 `stop()` 移除 |
| `FileHandle` | 4 | ✅ 全部 `defer { try? handle.close() }` |
| `Process` 子进程 | 1（Parquet） | ✅ `run()` + `waitUntilExit()`，临时目录 `defer` 删除，无僵尸 |
| `DispatchSourceTimer` / `Timer.scheduledTimer` | **0** | ✅ 未使用定时器，避免强引用环 |
| `Task.detached` | 6 | ✅ 均为一次性计算（PDF、OCR、解码），`await` 后即结束 |

逐条核对过的常驻循环：

- `MedCoreApp.swift` 的登出重试：60 秒轮询，位于 `.task { }`，`Task.sleep` 抛错即返回。
- `DocumentLibraryView.swift` 的云空间同步：30 秒轮询，`task(id:)` 绑定了账号与端点，切换即取消。
- `ContentAdaptationCoordinator` 的两处 `while true`：翻页扫描，每轮 `Task.checkCancellation()`。
- `ContentTranslationCache` 的 worker：同一时刻只有一个，`jobs`/`queue` 有上限（128）。
- `SyncEngine.start()`：单例去重（`guard task == nil`），失败指数退避。
- `ContentTranslationCache` 的巡检：`auditTask` 互斥，detached 执行，结束回写统计值。

## 动态门禁

新增 `MedCoreChecks --resource-only`，做两件事并断言常驻内存增长 < 96 MB：

1. 连续创建并打开 40 个题库存储实例（验证 SQLite 会话与句柄不累积）；
2. 3000 次缓存写入 + 3000 次读取 + 一次巡检（验证分桶存储不驻留数据）。

实测（2026-11-23）：

```
PASS: resource stability (40 store cycles + 3000 cache writes/reads;
      RSS 15.2MB → 31.4MB, growth 16.2MB)   耗时 2.8s
```

增长主要来自 SQLite 页缓存，属正常。该检查已并入 `--offline-regression` 全量套件。

## 未纳入自动化的部分

- **长时间交互的泄漏**：需 Instruments（Leaks / Allocations）挂真实使用 1 小时以上，
  属发布前人工项，记录在 `Upgrade-1.0.md` 的 D 阶段。
- **视图层 Task 的语义**：`Task { }` 在按钮动作里是"点火即忘"，语义正确但不是可取消任务；
  若未来出现"点了又点"导致重复请求，应改成持有 `Task` 引用并先取消旧任务。
- **SwiftUI 订阅**：`onReceive` 的 publisher 生命周期由 SwiftUI 管理，未逐一核对；
  当前仅 3 处，风险低。

## 结论

A5 判为通过：无可复现泄漏，已建立内存增长门禁。发布前仍需一次 Instruments 长跑作为 D 阶段证据。
