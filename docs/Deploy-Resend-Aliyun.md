# 部署到阿里云 DNS + Resend 发信

目标：`https://api.getmedcore.com` 提供账号与同步 API，`https://getmedcore.com` 提供下载页与 `/releases/macos/*`。

## 0. 当前已具备 / 仍缺

| 项 | 状态 |
|---|---|
| `A getmedcore.com` → `43.131.245.138` | ✅ 已就绪 |
| `A api.getmedcore.com` → `43.131.245.138` | ✅ 已就绪 |
| DNS 托管在阿里云（`dns15/16.hichina.com`） | ✅ |
| MX / SPF / DKIM / DMARC | ❌ 均无（Resend 会给出要填的记录） |
| 非敏感配置 `deploy/production.env.resend` | ✅ 已写好并通过 preflight |
| 服务器 SSH 目标 | ⏳ 待提供 |
| ACME 通知邮箱 | ⏳ 待确认（文件里是占位符） |
| Resend API Key | ⏳ 你生成后放服务器 secret，不进对话 |

## 1. Resend：添加并验证发信域名

1. 登录 [Resend 控制台](https://resend.com/domains) → **Add Domain** → 填 `getmedcore.com`。
2. Resend 会给出该域名专属的 DNS 记录（**值必须原样复制**，不要手输）：
   - DKIM：若干条 CNAME 或 TXT
   - SPF：一条 TXT（`send.getmedcore.com` 或根域）
   - 可选 MX：只有需要**收信**时才必须
3. 到阿里云 DNS 逐条添加，TTL 用默认或 600。
4. 回到 Resend 点 **Verify**。传播通常几分钟，最长 72 小时；失败可点 **Restart verification**。

参考：[Add and verify a domain](https://resend.com/docs/add-a-domain)

## 2. 阿里云 DNS 记录清单（按 Resend 给的值填）

| 类型 | 主机记录 | 值 | 说明 |
|---|---|---|---|
| CNAME/TXT | Resend 指定（如 `resend._domainkey`） | Resend 给出 | DKIM 签名，**原样复制** |
| TXT | `send`（或 Resend 指定） | `v=spf1 include:... ~all` | SPF，只允许 Resend 代发 |
| MX | `send`（可选） | Resend 给出 | 仅在开启收信时需要 |
| TXT | `_dmarc` | `v=DMARC1; p=none; rua=mailto:dmarc@getmedcore.com` | 先 `p=none` 观察，稳定后再收紧 |

> 根域已有的 A 记录不要动。SPF 与 DKIM 是发信能否进收件箱的关键，
> 验证通过前不要用 `verify@getmedcore.com` 对外声称可发信。

## 3. Resend：创建 API Key

控制台 → [API Keys](https://resend.com/api-keys) → 新建，权限选 **Sending access**，
域名限定为 `getmedcore.com`。得到的 `re_...` 字符串**只放在服务器**上。

## 3.5 服务器初始化（腾讯云轻量实测）

实例已知信息：`43.131.245.138`，首尔二区，2 核 / 2GB / 40GB SSD。

**必须做三件事，否则从外网什么都连不上**。实测过一轮：控制台放行后
ICMP 能通（318ms）而 TCP 22/80/443 仍超时——说明拦截在**实例操作系统自己**的防火墙上。

1. 控制台 → 轻量应用服务器 → **防火墙** → 放行 TCP 22 / 80 / 443（22 建议限制来源 IP）。
2. **OS 级防火墙**（在 OrcaTerm 里执行）：
   ```sh
   firewall-cmd --permanent --add-port=22/tcp
   firewall-cmd --permanent --add-port=80/tcp
   firewall-cmd --permanent --add-port=443/tcp
   firewall-cmd --reload
   firewall-cmd --list-ports
   ```
   若 `firewall-cmd` 不存在，先看 `ss -lntp | grep :22` 与 `systemctl is-active sshd`。
3. 把部署公钥加入服务器（控制台「SSH 密钥」绑定，或在 OrcaTerm 里写 `authorized_keys`）。

两层防火墙都放行后，从构建机验证：
```sh
nc -vz -G 5 43.131.245.138 22 && ssh -i ~/.ssh/medcore_deploy root@43.131.245.138 'echo SSH_OK'
```

然后在服务器上（OrcaTerm 里整段粘贴）执行初始化：

```sh
sh scripts/server-bootstrap.sh
```

它会装 Docker 与 compose 插件、加 **2GB swap**（2GB 内存跑镜像构建偏紧）、建 `/srv/medcore`。

## 4. 服务器准备

```sh
# 目录（按你的实际路径调整）
cd /srv/medcore && git clone <仓库> . && cd Server/deploy

# 三个 secret 文件（不要提交、不要贴到对话）
mkdir -p secrets
openssl rand -hex 32 > secrets/auth_secret          # 32+ 字节强随机，且必须跨重启保持稳定
printf '%s' 're_你的ResendKey' > secrets/resend_api_key
printf '%s' '你的DirectMail密码' > secrets/aliyun_dm_password
chmod 600 secrets/auth_secret secrets/resend_api_key secrets/aliyun_dm_password

# 容器以 UID 10001 运行，secret 需对其可读
chown 10001:10001 secrets/auth_secret secrets/resend_api_key secrets/aliyun_dm_password

# 非敏感配置
cp production.env.resend production.env
# 编辑 production.env，把 ACME_EMAIL 改成真实运维邮箱
```

> `MEDCORE_AUTH_SECRET` 轮换会让所有会话与同步游标失效。两个发信密钥泄露都等同允许他人
> 用你的域名发信，发现泄漏立刻在对应服务商后台撤销并重建。

## 4.5 双通道启用顺序

1. 两家分别完成域名验证（阿里云 DirectMail 控制台 + Resend 控制台各生成一套 DNS 记录）。
2. `flask --app account mail-policy` 无 error（SPF 需同时包含两家的 include）。
3. 分别做一次真实投递测试（默认 dry-run，必须加 `--send`）：
   ```sh
   flask --app account email-provider-verify aliyun 你的邮箱 --send
   flask --app account email-provider-verify resend 你的邮箱 --send
   ```
4. 两家都登记成功后，正式发信才会放行（`EMAIL_REQUIRE_VERIFIED_PROVIDERS=1`）。

## 4.5 部署包自检（不联网、不需要 Docker）

```sh
sh scripts/check-deploy-bundle.sh
```

四步：模块导入（漏拷文件会在这里暴露）、Dockerfile 覆盖、
`production.env.resend` + 占位密钥过 preflight、用 gunicorn 起真实进程验证
`/healthz` 与未鉴权 401（模拟容器 CMD）。

实测输出：

```
✅ account / email_delivery / verification / mail_policy / mail_admin
✅ 所有非测试模块都会被拷入镜像
✅ Offline checks passed.
✅ /healthz -> {"status":"ok"}
✅ 未鉴权同步请求被拒（401）
```

## 5. 起服务

```sh
cd /srv/medcore/Server/deploy
docker compose --env-file production.env config >/dev/null && echo "配置 OK"
docker compose --env-file production.env up -d --build
docker compose --env-file production.env ps
docker compose --env-file production.env logs -f caddy | head -30   # 看证书签发
```

容器启动前会跑 `preflight.py`，配置不合格会直接拒绝启动。

## 6. 验证

```sh
curl -fsS https://api.getmedcore.com/healthz && echo
curl -sSI https://api.getmedcore.com | grep -i strict-transport
curl -sSI https://getmedcore.com | head -5
# 证书链与到期
echo | openssl s_client -connect api.getmedcore.com:443 -servername api.getmedcore.com 2>/dev/null | openssl x509 -noout -dates -issuer
```

发信验证：用客户端走一次真实邮箱验证码登录（**收件人用你自己可控的邮箱**），
确认收件箱收到、查看邮件头 `spf=pass` 与 `dkim=pass`。收不到时先看
`docker compose logs api` 与 Resend 控制台的发送记录。

## 7. 客户端接线

设置 → 同步服务器地址填 `https://api.getmedcore.com` → 邮箱验证码登录。

联测（需要保存该地址与你自己的账号）：

```sh
MEDCORE_E2E_SYNC_URL=https://api.getmedcore.com sh scripts/e2e-sync.sh
```

> `scripts/e2e-sync.sh` 会启动本地临时服务端；对真实服务端只需要其中的
> `MedCoreChecks --e2e-sync-only` 部分，且要设置 `MEDCORE_TEST_LOGIN=0`（真实服务端不回显验证码）。

## 8. 排查清单

| 现象 | 排查方向 |
|---|---|
| Caddy 申请证书失败 | DNS 是否指向本机、80/443 是否放行、AAAA 是否有陈旧解析 |
| 启动即退出 | `docker compose logs api`，多半是 preflight 报的配置错误 |
| 验证码收不到 | Resend 域名是否 Verified、SPF/DKIM 是否 pass、是否进了垃圾箱 |
| 客户端报 `insecureURL` | 地址必须 `https://`（只有本地回环允许 http，且需显式环境变量） |
| 同步 403 | 设备未登记；客户端正常流程会自动 `POST /v1/auth/device` |

---

逐步操作（含 DNS 记录、验证命令、故障排查）见 `docs/Mail-Enablement-Guide.md`。
