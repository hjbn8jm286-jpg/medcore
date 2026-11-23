# 邮箱登录打通操作步骤

> **状态：已打通（2026-11-23）**。阿里云单通道生效，实测：投递成功 → 通道登记为已验证
> → 验证码登录返回 200 并创建账号。下文保留完整流程，供新增通道或迁移时参考。

目标：让 `noreply@mail.getmedcore.com` 能真实发信，从而恢复**邮箱验证码登录**（新用户注册的唯一非 Apple 入口）。

预计耗时：DNS 配置 30 分钟，等待生效 10 分钟–2 小时，服务器切换 10 分钟。

---

## 零、当前状态（2026-11-23 实测）

| 项 | 现状 |
|---|---|
| 发信域名 | `mail.getmedcore.com`（子域），四条记录**均已验证通过** |
| 发信地址 | `noreply@mail.getmedcore.com`（触发邮件，状态正常） |
| `TXT mail.getmedcore.com`（SPF） | ✅ `v=spf1 include:spf1.dm.aliyun.com -all` |
| `TXT aliyun-cn-hangzhou._domainkey.mail` | ✅ DKIM 已验证 |
| `TXT _dmarc.mail` | ✅ `v=DMARC1;p=none;rua=…` |
| `MX mail.getmedcore.com` | ✅ `mx01.dm.aliyun.com` |
| `TXT getmedcore.com`（根域 SPF） | 不存在（发信走子域，不影响） |
| `TXT _dmarc.getmedcore.com` | **不存在** |
| `MX getmedcore.com` | **不存在** |
| `TXT resend._domainkey…` | **不存在** |
| DNS 服务商 | 阿里云（`dns15/16.hichina.com`） |
| `POST /v1/auth/email/code/request` | **503**（无可用发信通道） |
| `POST /v1/auth/apple` | 401（配置齐全，可用） |

结论：**新用户目前只能通过 Apple 登录注册**。邮箱路径代码完备，只差 DNS 与密钥。

---

## 一、前置条件

- [ ] 阿里云账号已完成**实名认证**（DirectMail 强制要求）
- [ ] `getmedcore.com` 的 DNS 托管在阿里云（已确认）
- [ ] 能收到 `jueshiqinyin@qq.com` 的邮件（做投递测试用）

---

## 二、Resend（海外与兜底通道）

1. 打开 https://resend.com → 注册（可用 GitHub 或邮箱）
2. 左侧 **Domains** → **Add Domain** → 填 `getmedcore.com` → Region 选 `us-east-1`
3. 页面会列出 3–4 条 DNS 记录，**先别关**，稍后逐条加到阿里云：

   | 类型 | 主机记录 | 示例值 |
   |---|---|---|
   | TXT | `resend._domainkey` | `p=MIGfMA0GCSq…`（很长，完整复制） |
   | TXT | `send` | `v=spf1 include:amazonses.com ~all` |
   | MX | `send` | `feedback-smtp.us-east-1.amazonses.com`（优先级 10） |

4. 加完记录回到 Resend 点 **Verify DNS Records**，状态变为 **Verified**（通常 5–30 分钟）
5. 左侧 **API Keys** → **Create API Key** → 名称 `medcore-prod` → 权限选 **Sending access** → 复制 `re_` 开头的密钥

> 免费额度：每天 100 封、每月 3000 封，个人项目够用。

---

## 三、阿里云邮件推送 DirectMail（国内优先通道）

1. 控制台搜索「**邮件推送**」→ 开通服务（按量付费，无月费）
2. **邮件设置 → 发信域名** → 新建域名 → `getmedcore.com`
3. 它会给出的记录（与 Resend 的**不冲突**，主机名不同）：

   | 类型 | 主机记录 | 说明 |
   |---|---|---|
   | TXT | `@` 或按提示 | SPF，**需与 Resend 的合并成一条**（见第四节） |
   | TXT | `aliyun-cn-hangzhou._domainkey` 之类 | DKIM |
   | MX | `@` | 可选，用于退信接收 |

4. 回到发信域名页面点 **验证**，状态变为**已验证**
5. **邮件设置 → 发信地址** → 新建 → `noreply@mail.getmedcore.com` → 点「SMTP 设置」设密码（8 位以上，2 分钟生效）

---

## 四、DNS 记录汇总（阿里云云解析控制台）

进入：云解析 DNS → `getmedcore.com` → 解析设置 → 添加记录。

### 4.1 SPF：**只能有一条 TXT**

这是最容易出错的一步。如果已经有 `v=spf1` 开头的 TXT，**修改它**，不要新增；两条 SPF 会让所有邮件验证失败。

合并后的值形如：

```
v=spf1 include:spf.aliyun.com include:_spf.resend.com ~all
```

- 类型 `TXT`，主机记录 `@`，TTL 600
- 两家的 include 域名以各自控制台给出的为准，不要照抄

### 4.2 DKIM：两家各一条，互不影响

| 类型 | 主机记录 | 值来源 |
|---|---|---|
| TXT | `resend._domainkey` | Resend 控制台 |
| TXT | （阿里云给的主机名） | DirectMail 控制台 |

DKIM 的值很长（几百字符），**必须完整复制**，不能换行或截断。

### 4.3 DMARC：先宽松

| 类型 | 主机记录 | 值 |
|---|---|---|
| TXT | `_dmarc` | `v=DMARC1; p=none; rua=mailto:dmarc@getmedcore.com` |

`p=none` 表示"只观察不拦截"。等两家都验证通过、稳定运行一周后再改 `quarantine`。

### 4.4 MX（Resend 退信处理）

| 类型 | 主机记录 | 优先级 | 值 |
|---|---|---|---|
| MX | `send` | 10 | `feedback-smtp.us-east-1.amazonses.com` |

注意：**不要**给根域名 `@` 加这条 MX，否则会把你的正常邮箱收件抢走。

---

## 五、验证 DNS 是否生效

在本机终端执行（约 10 分钟后）：

```sh
dig +short TXT getmedcore.com
dig +short TXT _dmarc.getmedcore.com
dig +short TXT resend._domainkey.getmedcore.com
dig +short MX send.getmedcore.com
```

期望：

```
"v=spf1 include:spf.aliyun.com include:_spf.resend.com ~all"    ← SPF 只有一条
"v=DMARC1; p=none; rua=mailto:dmarc@getmedcore.com"
"p=MIGfMA0GCSq..."                                              ← DKIM 有值
10 feedback-smtp.us-east-1.amazonses.com.
```

任何一条为空，说明还没生效或加错了主机记录。可以用 `dig @8.8.8.8` 再试一次排除本地缓存。

---

## 六、把密钥交给我（不进对话）

```sh
cd ~/Documents/ChatGPT/MedCore && sh scripts/setup-mail-secrets.sh
```

依次输入 Resend 密钥和 DirectMail SMTP 密码，**输入时不回显**。脚本会打印一个临时目录，例如 `/tmp/medcore-mail-Ab3xY9`。

把这个路径发给我即可。密钥不会出现在对话里，上传后请删除该目录。

---

## 七、我在服务器上会做什么（透明说明）

```sh
# 1. 上传两个密钥到 /etc/medcore/secrets/（权限 10001:10001，0600）
# 2. 在 production.env 追加：
EMAIL_PROVIDERS=aliyun,resend
EMAIL_PROVIDER_PER_MINUTE=30
EMAIL_REQUIRE_VERIFIED_PROVIDERS=0     # 先设为 0，两家验证通过后再改 1
SMTP_FROM=noreply@mail.getmedcore.com
ALIYUN_DM_SMTP_HOST=smtpdm.aliyun.com
ALIYUN_DM_SMTP_PORT=465
ALIYUN_DM_SMTP_SECURITY=ssl
ALIYUN_DM_USER=noreply@mail.getmedcore.com
ALIYUN_DM_FROM=noreply@mail.getmedcore.com
RESEND_FROM=noreply@mail.getmedcore.com

# 3. compose 增加两个 secret 挂载与环境变量
# 4. 重启 api，跑 mail-policy 与投递验证
```

---

## 八、功能验证（必须逐项通过）

### 8.1 DNS 策略检查

```sh
docker compose exec api flask --app account mail-policy
```

期望：**没有 `[error]` 行**。

### 8.2 两家各自真实投递

```sh
docker compose exec api flask --app account email-provider-verify resend  jueshiqinyin@qq.com --send
docker compose exec api flask --app account email-provider-verify aliyun  jueshiqinyin@qq.com --send
```

期望：`jueshiqinyin@qq.com` **各收到一封**。检查垃圾箱。

### 8.3 端到端注册

1. 打开 MedCore → 邮箱登录 → 输入你的邮箱 → 发送验证码
2. 收到六位验证码 → 输入 → 设置密码 → 完成注册
3. 退出后用**邮箱+密码**重新登录

### 8.4 审计记录

```sql
-- 应能看到每次发送的记录与结果
SELECT provider, purpose, outcome, created FROM email_audit ORDER BY created DESC LIMIT 10;
```

---

## 九、收尾

- [ ] 两家都验证通过后，把 `EMAIL_REQUIRE_VERIFIED_PROVIDERS` 改为 `1` 并重启
  （此后未验证的通道不会被用于正式发信）
- [ ] 运行一周观察 `email_audit` 的失败率
- [ ] 没有异常后，DMARC 改为 `v=DMARC1; p=quarantine; rua=mailto:dmarc@getmedcore.com`
- [ ] 在 Resend / DirectMail 后台设置用量告警（防止被刷）

---

## 十、故障排查

| 现象 | 可能原因 | 处理 |
|---|---|---|
| `mail-policy` 报 `spf-provider-missing` | SPF 里缺该服务商的 include | 合并进同一条 SPF |
| 报 `dkim-missing` | DKIM 未加或值被截断 | 重新完整复制，注意 255 字符分段规则（阿里云自动分段，自己加需用双引号分段） |
| 发送返回 550/553 | 发信地址未验证或域名与 From 不一致 | 检查 DirectMail 发信地址状态、`SMTP_FROM` 域名 |
| 返回 503（切换后） | 两家都未通过验证且 `REQUIRE_VERIFIED=1` | 先设 0 验证 |
| 邮件进了垃圾箱 | 新域名无信誉 | 正常现象；保持 SPF/DKIM/DMARC 正确，几天后好转 |
| 收不到验证码 | 被拦截或地址写错 | 看 `email_audit` 的 outcome；让对方检查垃圾箱 |
| 中文乱码 | 编码问题 | 代码已用 UTF-8 编码，一般不会出现 |

---

## 十一、成本

| 项 | 费用 |
|---|---|
| Resend | 免费额度 100 封/天、3000 封/月；超出 $20/月 |
| 阿里云 DirectMail | 按量计费，约 ¥0.002–0.003/封；每日 200 封内通常有几元 |
| DNS 记录 | 免费 |

个人/小团队规模基本不会有实际支出。

---

## 十二、实际结果与经验（2026-11-23）

| 项 | 结果 |
|---|---|
| 发信域名 | `mail.getmedcore.com`（子域，四条记录早已验证通过） |
| 发信地址 | `noreply@mail.getmedcore.com`（触发邮件） |
| 通道 | 阿里云单通道（Resend 暂未启用） |
| 真实投递 | ✅ `aliyun 投递成功，已登记为已验证通道` |
| 验证码登录 | ✅ `POST /v1/auth/email/code` → 200，返回 accessToken/userID |
| 发信审计 | `email_audit`: aliyun / login / sent |

### 踩过的三个坑

1. **只允许已验证通道的开关默认开启**
   `EMAIL_REQUIRE_VERIFIED_PROVIDERS` 默认 `1`，旧部署没设这个变量，升级到新代码后
   所有通道被过滤掉，发信直接 503。首次部署新代码时必须显式设为 `0`，
   完成真实投递后再改回 `1`。

2. **改了控制台密码会让旧密码失效**
   重置 SMTP 密码后，服务器上保存的旧密码立刻不可用（实测 535 `@ud010201`）。
   改密码后必须同步更新 `/etc/medcore/secrets/`。

3. **策略检查与配置不一致会误报**
   `mail-policy` 原先硬编码期望通道 `("aliyun","resend")`、DKIM 选择器列表里没有
   `aliyun-cn-hangzhou`，导致只配阿里云时误报 `spf-provider-missing` 与 `dkim-missing`。
   已改为按 `EMAIL_PROVIDERS` 取期望通道，并支持 `DKIM_SELECTORS` 覆盖。
