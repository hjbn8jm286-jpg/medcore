# MedCore 运维手册

面向：发版、部署、回滚、故障处置。命令都在仓库根目录执行，除非注明 `cd Server`。

## 一、发版（本机）

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

# 1. 跑全量自检（任一失败就不要发）
swift build --scratch-path /private/tmp/medcore-upgrade -c debug
/private/tmp/medcore-upgrade/debug/MedCoreChecks --offline-regression
cd Server && python -m unittest discover -p "test_*.py" && cd ..
sh scripts/e2e-sync.sh

# 2. 构建 + 签名（+ 公证）
sh scripts/release.sh 1.0.0 200
MEDCORE_NOTARY_PROFILE=medcore sh scripts/release.sh 1.0.0 200   # 有公证凭据时

# 3. 生成下载页与白名单
sh scripts/build-download-site.sh 1.0.0 200 /private/tmp/MedCoreRelease/MedCore-1.0.0-200.zip

# 4. 产物完整性校验（缺文件或摘要不符会非 0 退出）
sh scripts/check-site-artifacts.sh
```

产物：`/private/tmp/MedCoreRelease/MedCore-1.0.0-200.zip`，清单同名 `.json`。

**注意**：`security find-identity` 有多张证书时，`build-app.sh` 的自动选证会退化为 ad-hoc 签名，
导致 TeamIdentifier 变化、Keychain 里已存的 API Key 失效。必须显式传
`MEDCORE_SIGNING_IDENTITY="Developer ID Application: Zihao Dang (3P3Y8A46T6)"`（`release.sh` 已默认）。

## 二、部署服务端（服务器）

```sh
cd /srv/medcore && git clone <仓库> . && cd Server/deploy
mkdir -p secrets && chmod 700 secrets
openssl rand -hex 32 > secrets/auth_secret          # 强随机且跨重启保持稳定
printf '%s' 're_xxx'    > secrets/resend_api_key
printf '%s' 'dm-pass'   > secrets/aliyun_dm_password
chmod 600 secrets/*
chown 10001:10001 secrets/*                          # 容器以 UID 10001 运行

cp production.env.resend production.env
vi production.env                                    # 填 ACME_EMAIL，确认域名与发件人
docker compose --env-file production.env config >/dev/null && echo "配置 OK"
docker compose --env-file production.env up -d --build
docker compose --env-file production.env logs -f caddy | head -30   # 看证书签发
```

上传下载页（在构建机）：

```sh
sh scripts/check-site-artifacts.sh                    # 先校验
rsync -av Server/deploy/public-mac/ <user>@<host>:/srv/medcore-public/
```

验证：

```sh
curl -fsS https://api.getmedcore.com/healthz && echo
curl -sSI https://getmedcore.com | head -5
echo | openssl s_client -connect api.getmedcore.com:443 -servername api.getmedcore.com 2>/dev/null \
  | openssl x509 -noout -dates -issuer
docker compose --env-file production.env exec api flask --app account mail-policy
docker compose --env-file production.env exec api flask --app account email-provider-status
```

**发信前必须**：两家服务商分别完成域名验证 → `mail-policy` 无 error →
两家各做一次 `email-provider-verify <provider> <你的邮箱> --send` 且实际收到。
未验证的通道会被 `EMAIL_REQUIRE_VERIFIED_PROVIDERS=1` 自动跳过。

## 三、回滚

**客户端**：保留上一版 zip 与 `~/.Trash`/备份目录里的旧 `.app`，直接把旧版拖回
「应用程序」覆盖即可。下载页回滚 = 用旧版本的参数重跑
`scripts/build-download-site.sh`，并保留旧包在 `downloads/`。

**服务端**：

```sh
docker compose --env-file production.env down          # 不要加 -v，否则删数据卷
git checkout <上一个 tag>
docker compose --env-file production.env up -d --build
```

数据卷 `private_data` 与 `caddy_data` 必须保留；`auth_secret` 轮换会让所有会话与同步游标失效，
回滚时不要换 secret。

## 四、故障排查

| 现象 | 排查 |
|---|---|
| 容器起不来 | `docker compose logs api`，多半是 preflight 报的配置错误 |
| 证书签发失败 | DNS 是否指向本机、80/443 是否放行、是否有陈旧 AAAA |
| 验证码收不到 | Resend/DirectMail 后台看发送记录；`mail-policy` 看 SPF/DKIM；查垃圾箱 |
| 客户端 `insecureURL` | 地址必须 `https://`；只有本地回环允许 http 且需显式环境变量 |
| 同步 403 | 设备未登记；正常流程会自动 `POST /v1/auth/device` |
| 同步 426 | 账号已切到协议 2，旧客户端会被拒绝，本机数据保留 |
| 客户端 CPU 高 | 看是否首次启动在迁移翻译缓存（数秒），或检索索引在建 |

## 五、日常运维

- **备份**：`private_data` 卷内的 SQLite 是唯一权威数据。用
  `Server/deploy/backup_sqlite.py` 做一致性备份并异地保存；备份文件同样加密存放。
- **日志**：容器日志已限制 `max-size=10m, max-file=3`；服务端不记录请求体、令牌与验证码。
- **磁盘**：教材包按章存放，注意 `private_data` 增长；定期检查 `du -sh`。
- **密钥轮换**：
  - `MEDCORE_AUTH_SECRET`：会让所有会话/游标失效，需公告后停服轮换。
  - Resend / DirectMail 密钥：可在服务商后台新建后替换 secret 并重启 api。
  - 发布者签名密钥（公共包）：更换后必须同步更新客户端信任的公钥。

## 六、紧急处置

**密钥泄露**：立即在服务商后台撤销 → 更新服务器 secret → 重启 api →
检查 `email_audit` 有无异常发送量与收件人分布。

**错误发布**：把下载页回滚到上一版（重跑 `build-download-site.sh` 并恢复旧 zip）→
在 `releases.json` 移除问题版本 → 若已公证，旧包仍可正常分发，无需撤销公证。

**数据损坏**：停 api → 用最近一致性备份替换 `accounts.sqlite` → 起 api →
用客户端做一次登录与同步验证。

## 七、相关文档

- `docs/Release-Checklist.md`：发版逐项清单
- `docs/Release-Notes-1.0.md`：对外变更说明
- `docs/Release-Readiness.md`：验收证据与待办外部输入
- `docs/Deploy-Resend-Aliyun.md`：DNS 与邮件服务配置
- `docs/Email-Architecture.md`：双通道邮件设计
- `docs/Repo-Hygiene.md`：仓库体积与产物管理
