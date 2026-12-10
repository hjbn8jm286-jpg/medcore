# 邮件投递架构（双通道）

最后更新：2026-11-23

## 目标

| 要求 | 落点 |
|---|---|
| 阿里云 DirectMail 国内优先，Resend 海外优先/备用 | `EMAIL_PROVIDERS=aliyun,resend`（顺序即优先级） |
| 统一 Provider 接口，支持 SMTP/API 适配器 | `email_delivery.py`：`SmtpProvider` / `ResendApiProvider` |
| 注册、登录、找回密码共用验证码服务 | `verification.py`，用 `purpose` 区分 |
| 发送失败在限流/重试内自动切换 | `EmailService.send`：通道内重试 → 换通道 |
| 切换不重新生成验证码 | 服务只投递；生成在 `issue_code` 一次完成 |
| SPF/DKIM/DMARC 检查 | `mail_policy.py` + `flask --app account mail-policy` |
| 密钥只在安全配置 | `*_FILE` 挂载 secret，审计不记录 |
| 限流/有效期/错误次数/审计 | `ProviderLimiter`、`challenges`、`email_audit`、`verification_audit` |
| 两家真实验证后才正式发送 | `email_provider_verification` + `EMAIL_REQUIRE_VERIFIED_PROVIDERS=1` |

## 投递流程

```
请求验证码
  └─ VerificationService.issue(email, purpose)      ← 只在这里生成一次
       └─ send_mail(address, code, purpose)
            └─ EmailService.send(OutgoingEmail)
                 ├─ aliyun（SMTP smtpdm.aliyun.com:465）
                 │    失败 → 同通道重试（最多 2 次，指数退避）
                 └─ resend（HTTP API api.resend.com/emails）
                      成功即返回；全失败 → 503，验证码作废，可重新申请
```

**重试与切换规则**：

| 错误类别 | 行为 |
|---|---|
| `network` / `rate_limited` | 同通道重试，耗尽后换通道 |
| `auth` / `config` / `permanent` | 不重试，直接换通道 |
| 通道被 ProviderLimiter 限流 | 跳过该通道（用户侧不受影响） |

**切换不重新生成验证码**：验证码由 `issue_code` 生成一次并以纯文本传入投递层；
`test_email_platform.py::test_switch_does_not_regenerate_code` 断言生成器只被调用一次，
且两条通道收到的正文完全一致。

## 验证码与审计

- 有效期 10 分钟；错误 5 次后锁定（需重新申请）；成功即一次性删除。
- `purpose` 参与 challenge 键：`login` 与 `reset` 互不串用（有测试）。
- `verification_audit`：用途、结果（issued/verified/mismatch/expired/locked）、收件人哈希。
- `email_audit`：用途、通道、第几次尝试、结果、错误类别、耗时毫秒、收件人哈希。
- 两张审计表都**不含验证码、密钥、明文邮箱**。

## 环境变量

| 变量 | 说明 |
|---|---|
| `EMAIL_PROVIDERS` | 逗号分隔的顺序，默认 `aliyun,resend` |
| `ALIYUN_DM_SMTP_HOST` | 默认 `smtpdm.aliyun.com` |
| `ALIYUN_DM_SMTP_PORT` / `_SECURITY` | 465 / `ssl`（或 587 / `starttls`） |
| `ALIYUN_DM_USER` / `ALIYUN_DM_FROM` | 发信账号与发件人（通常同一地址） |
| `ALIYUN_DM_PASSWORD` 或 `_FILE` | DirectMail SMTP 密码，**只放服务器 secret** |
| `RESEND_API_KEY` 或 `_FILE` | Resend API Key，**只放服务器 secret** |
| `RESEND_FROM` | 发件人，缺省回落到 `SMTP_FROM` |
| `EMAIL_PROVIDER_PER_MINUTE` | 单通道每分钟上限，默认 30 |
| `EMAIL_REQUIRE_VERIFIED_PROVIDERS` | 默认 `1`：未完成真实验证的通道不会被用于正式发信 |

## 运维命令（在 Server 目录）

```sh
flask --app account mail-policy            # SPF/DKIM/DMARC 检查；有阻断项返回非 0
flask --app account email-provider-status  # 已配置通道与验证状态
flask --app account email-provider-verify aliyun you@example.com --send   # 真实投递测试
flask --app account email-provider-verify resend you@example.com --send
```

`email-provider-verify` 默认 dry-run，必须显式 `--send` 才会真的发信；
发送成功才写入 `email_provider_verification`。

## 测试覆盖（21 个，全部离线）

`test_email_platform.py`（15）：
- 故障切换保内容、切换不重新生成验证码、认证错误不重试、全失败分类、Provider 限流、审计脱敏；
- 验证码一次性/过期/锁定/purpose 隔离/审计不含码；
- SPF 缺失、多条 SPF、+all、provider include 缺失、DKIM 缺失、DMARC 缺省与 p=none。

`test_email_integration.py`（6，真实 socket）：
- Resend 适配器打本地 HTTP 服务：Authorization 头、JSON 体、from/to/正文；
- 429 → `rate_limited` 分类；401 不重试直接切换；SMTP 失败后切到 Resend；
- SMTP 适配器的消息头与登录参数；明文安全模式被拒。

运行：`cd Server && python -m unittest discover -p "test_*.py"`（当前共 83 个）。

## 启用正式发送的前置

1. 两家服务商各自完成域名验证（Resend 后台生成 DNS 记录，阿里云 DirectMail 同理）。
2. `mail-policy` 无 error（SPF 含两家 include、DKIM 有记录、DMARC 至少 `p=none`）。
3. 对两家分别跑一次 `email-provider-verify ... --send`，收件箱实际收到。
4. 服务器两个 secret 文件到位（`secrets/auth_secret`、`secrets/smtp_password` 或对应 `_FILE`）。
5. 保持 `EMAIL_REQUIRE_VERIFIED_PROVIDERS=1`；未验证的通道会被自动跳过，而不是被误用。
