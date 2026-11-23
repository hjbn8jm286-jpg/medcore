# 云同步（C 阶段）验证与现状

2026-11-23。本文记录 C 阶段的真实验证手段、客户端/服务端现状，以及距离"可对外发布"还差什么。

## 服务端：本地测试套件已跑通

服务端是 Flask 应用（`Server/account.py`，入口 `account:app`），自带 16 个测试文件。

**实测结果：62 个测试全部通过，耗时 6.8 秒。**

```sh
# 用系统 python 建 venv（见下方"已知坑"）
/usr/bin/python3 -m venv /tmp/medcore-server-venv
/tmp/medcore-server-venv/bin/pip install -q -r Server/requirements.txt
cd Server && /tmp/medcore-server-venv/bin/python -m unittest discover -p "test_*.py"
```

覆盖范围（按文件名）：账号与登录、Apple/Google 登录、密码恢复、会话续期、SMTP 投递、
社区投稿与审核、私人库、私人同步、同步加固、同步协议升级、重启恢复、上线前自检、公告。

### 已知坑：不能直接用 DSH 自带的 python

`cryptography` 的预编译 `.so` 带第三方签名，与 DSH 运行时 python 的 Team ID 不同，
在加固运行时下会报：

```
mapping process and mapped file (non-platform) have different Team IDs
```

必须用 `/usr/bin/python3`（系统 Python 3.9）建 venv，它没有库校验限制。

## 客户端：链路完整

`Sources/MedCore/PrivateSyncRuntime.swift` 已经把整条链装好：

```
登录 → 读 keychain 里的 sync-token → HTTP 注册设备 → 拉取 capabilities
     → 按 activeProtocol 选 v1/v2（独立 ledger 命名空间）
     → SyncEngine(transport: HTTPSyncTransport(endpoint, token, version))
     → SyncRunner 轮询（成功 30s / 失败指数退避至 3600s）
     → 私人库文件同步并行 30s 轮询
```

- 冲突解决三选一已在 `SyncEngine.resolve`：`cloud` / `local` / `both`（both 会生成冲突副本）。
- 离线保留：`outbox` 与 `SyncLedger` 分离，失败不清空。
- 协议升级：服务端返回 426 时提示"本机数据已保留"，不会用旧协议继续推。

## 已具备的自动化（离线仿真）

`MedCoreChecks --offline-regression` 中的同步相关用例：

- 两设备适配器仿真、增量游标、stale-ack 安全、离线保留、等时冲突解决、账号隔离；
- 225 条离线编辑经有界轮次上传并跨页拉取；
- 编码字节分批上传、超大单条拒绝；
- 知识点 keep-both 冲突、崩溃重放幂等。

## 真实端到端联测（已通过）

```sh
sh scripts/e2e-sync.sh          # 默认 8791 端口
sh scripts/e2e-sync.sh 8793     # 换端口
```

脚本会：起本地 Flask（临时密钥与库）→ 等就绪 → 跑 `MedCoreChecks --e2e-sync-only` → 清理进程。

覆盖链路：登录（验证码→会话令牌）→ 设备登记 → 设备 A 推送 → 设备 B 拉取（内容与 revision 一致）
→ 设备 B 用陈旧版本并发写（不得静默覆盖）→ 无效令牌被拒。

两条为联测专设、生产不生效的开关：

| 开关 | 作用 | 生产安全性 |
|---|---|---|
| `MEDCORE_TEST_LOGIN=1` | 验证码回显、跳过邮件 | 不设置即完全不生效 |
| `MEDCORE_SYNC_ALLOW_INSECURE_LOOPBACK=1` | 允许回环地址走 http | 需同时满足"环境变量 + 回环地址"，公网地址仍强制 HTTPS |

## 距离发布还差什么

| 缺口 | 性质 | 说明 |
|---|---|---|
| ~~真实端到端验证~~ **已通过** | — | `scripts/e2e-sync.sh` 覆盖登录→设备登记→推送→跨设备拉取→并发写→无效令牌。 |
| **服务端部署** | 运维 | `Server/deploy/` 已有 Caddyfile、Dockerfile、compose（含 apple / private-library 两套）。需要域名、TLS、环境变量（`MEDCORE_AUTH_SECRET`、SMTP、Apple 私钥）。 |
| **账号凭据** | 外部 | 邮件验证码需要 SMTP 服务；Apple 登录需要 App ID 与服务端私钥。 |
| **协议文档同步** | 工程 | `docs/Private-Sync-API.md` 需与 v2 实现逐条对齐复核。 |

## 结论

C 阶段**代码侧没有明显缺口**，卡的是部署与凭据这类外部依赖。
下一步可做且不依赖外部的两件事：

1. 写一个测试专用登录通道（`MEDCORE_TEST_LOGIN=1` 时验证码写入响应），
   然后做真客户端 ↔ 本地服务端的自动化联测；
2. 逐条复核 `docs/Private-Sync-API.md` 与代码实现是否一致。
