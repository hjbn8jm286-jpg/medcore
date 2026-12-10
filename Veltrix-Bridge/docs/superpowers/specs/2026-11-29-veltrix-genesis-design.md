# VELTRIX GENESIS · 设计规格（用户授权即批准）

> 用户指令：「立即开展实际工程工作。不需要再次等待普通设计确认。」
> 本文档将 GENESIS G0–G15 固化为可执行规格；后续只做增量修订，不再阻塞实施。

## 战略转型（G0）

- 停止盲目增模块/架构名/功能数。
- 融合已实现、落地未实现、精炼冗余。
- 目标：更强智能、更自然交互、更高效率、更低消耗、更稳运行。

## 优先级闸门

| 级 | 内容 | 本轮动作 |
|----|------|----------|
| P0 | Telegram 交互与真实任务受理 | 立即打磨 + 失败分类 |
| P1 | 架构审计 + MATRIX 110 基线 | 能力账本 + 110 回归保护 |
| P2 | 移动端 + 真实应用行动 | OMNIVERSE 闭环深化 |
| P3 | 共享认知 / 能力组合 / 经验复利 | 复用现有 nexus/experience |
| P4 | OMNIVERSE↔PARADOX | 隔离实验回流机制 |
| P5 | 精简架构 / 资源 / 故障免疫 | 对账去重、不破坏基线 |
| P6 | 长期生产力验收 | 指标骨架；72h/7d 不提前 PASS |

## 能力状态枚举（G1）

`stable_implemented` | `implemented_buggy` | `implemented_underused` | `partial` | `interface_only` | `design_only` | `duplicate`

规划完成 ≠ 功能完成。必须以代码 + 运行证据为准。

## 失败分类（G2）

不得统一错误码掩盖：

1. `understand_fail` — 理解失败  
2. `capability_gap` — 能力缺失  
3. `permission_deny` — 权限不足  
4. `resource_limit` — 预算/席位/硬件（须再分子类）  
5. `exec_fail` — 执行失败  

普通闲聊不得强制进 Goal。

## 非目标

- 不绕过 HARD_RISK / 审批 / 服务商额度 / 硬件门禁。  
- 不提前宣告 72h/7d 通过。  
- 不以模块数量为 KPI。

## 交付物

实际代码、运行证据、测试报告、性能对比、未决问题清单。
