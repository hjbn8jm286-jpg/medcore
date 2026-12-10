# 服务器部署记录（1.0 服务端）

## 实例

| 项 | 值 |
|---|---|
| 云 | 腾讯云轻量应用服务器（首尔二区） |
| IPv4 | `43.131.245.138` |
| 系统 | OpenCloudOS（无 firewalld，iptables 内置 `YJ-FIREWALL-INPUT` 链） |
| 规格 | 2 核 / 2GB / 40GB SSD |
| 域名 | `api.getmedcore.com`（API）、`getmedcore.com`（下载页） |

## 访问方式（重要）

**从中国大陆直连 22/80/443 全部超时，ICMP 可通**；通过本机系统代理
（`127.0.0.1:9981`，HTTP/HTTPS/SOCKS）访问则完全正常。已确认不是服务器侧问题
（经代理同样命中云防火墙与系统 iptables，仍正常）。

因此所有运维命令都走代理：

```sh
ssh -i ~/.ssh/medcore_deploy -o "ProxyCommand=nc -X 5 -x 127.0.0.1:9981 %h %p" root@43.131.245.138
```

`~/.ssh/config` 里加一段可省掉这串参数：

```
Host medcore
    HostName 43.131.245.138
    User root
    IdentityFile ~/.ssh/medcore_deploy
    ProxyCommand nc -X 5 -x 127.0.0.1:9981 %h %p
```

**但站点对国内是可达的**：用 iPhone 5G（中国移动）打开 `https://getmedcore.com`，
正常显示 1.0 下载页。说明到达该 IP 的链路对中国大陆整体是通的，
超时只发生在特定宽带/路由上（本机所在网络）。**不需要迁地域。**

排查结论排序：

| 现象 | 结论 |
|---|---|
| ICMP 通、TCP 22/80/443 直连超时 | 该网络到该 IP 的 TCP 被拦 |
| 经本机代理访问正常 | 服务器侧（云防火墙 + iptables）无问题 |
| 手机 5G 直连正常 | 不是 IP 级封锁，是局部线路问题 |

## 目录结构

```
/opt/medcore/releases/medcore-production-deploy-20261120/   旧版本（保留，可回滚）
/opt/medcore/releases/medcore-1.0-20261123-134004/          1.0 版本（当前运行）
/opt/medcore/backups/                                       数据备份
/etc/medcore/production.env                                 环境变量（0600）
/etc/medcore/secrets/{auth_secret,smtp_password,apple_signin}
/srv/medcore-public/{index.html,downloads.caddy,downloads/}  下载站
```

数据卷：`medcore_private_data` → 容器 `/data`（`accounts.sqlite`，2.7MB）。

## 升级过程（2026-11-23）

```sh
# 1. 备份
cp /etc/medcore/production.env /opt/medcore/backups/pre-1.0-<ts>/
cp /var/lib/docker/volumes/medcore_private_data/_data/accounts.sqlite .../pre-1.0-<ts>/
docker tag medcore-api:20261121-account-methods medcore-api:rollback-20261121

# 2. 新目录 + 同步代码
mkdir -p /opt/medcore/releases/medcore-1.0-<ts>
rsync -az Server/ root@host:/opt/medcore/releases/medcore-1.0-<ts>/Server/

# 3. 修权限（关键）
chmod -R a+rX /opt/medcore/releases/medcore-1.0-<ts>/Server

# 4. 原地升级（必须显式 -p medcore，否则会新建项目和卷）
docker compose -p medcore -f compose.production.yaml \
  --env-file /etc/medcore/production.env up -d --build

# 5. 验证
curl -fsS https://api.getmedcore.com/healthz
docker compose ... exec -T api flask --app account mail-policy
```

### 踩到的两个坑

1. **文件权限**：本地源文件是 `600`，`rsync` 原样保留，容器内 `UID 10001` 读不到
   → `PermissionError: '/app/email_delivery.py'`。必须 `chmod -R a+rX`。
2. **compose 项目名**：新目录名会生成新项目名（`medcore-1.0-...`），导致新建网络/卷、
   且 80/443 被旧容器占用而启动失败。必须显式 `-p medcore` 原地替换。

### Caddyfile 路径变更

新版 Caddyfile 引用 `/srv/medcore-public`，旧版用 `/config/medcore-public`（在 caddy 卷里）。
处理方式：把旧站点内容复制到 `/srv/medcore-public`，并在 compose 里加：

```yaml
- /srv/medcore-public:/srv/medcore-public:ro
```

`downloads.caddy` 是下载白名单，Caddy 用 `import` 引入；缺文件会导致 Caddy 无法启动。

## 备份

`/usr/local/bin/medcore-backup`：用 `sqlite3.backup()` 做一致性快照，保留 14 天。
已装 crontab：每天 03:20 执行。手动验证通过：

```
/opt/medcore/backups/accounts-20261123-134432.sqlite
```

## 当前邮件配置（2026-11-23 已启用）

阿里云 DirectMail 单通道已启用并完成真实投递验证：

```
EMAIL_PROVIDERS=aliyun
EMAIL_REQUIRE_VERIFIED_PROVIDERS=1
SMTP_FROM=noreply@mail.getmedcore.com
ALIYUN_DM_SMTP_HOST=smtpdm.aliyun.com  / PORT=465 / SECURITY=ssl
ALIYUN_DM_USER=noreply@mail.getmedcore.com
```

密钥：`/etc/medcore/secrets/aliyun_dm_password`（10001:10001, 0400）。
Resend 未启用，补上后设 `EMAIL_PROVIDERS=aliyun,resend` 即自动双通道。

## 历史邮件配置

沿用旧部署的**传统 SMTP**（`smtp_password` 密钥），双通道代码已上线但未启用
（缺 Resend / 阿里云 DirectMail 密钥）。`mail-policy` 实测结果：

```
[error] spf-provider-missing: SPF 记录里没有 resend
[error] dkim-missing: 未找到任何 DKIM 选择器记录
[warn]  dmarc-none: DMARC 为 p=none
```

启用双通道前必须在阿里云 DNS 补齐 SPF/DKIM/DMARC，并把两家密钥放进
`/etc/medcore/secrets/`，然后在 `production.env` 设 `EMAIL_PROVIDERS=aliyun,resend`。

## 安装包

- 线上：`MedCore-1.0.0-201.zip`（已公证并装订，24,272,926 字节）
- 白名单：`/srv/medcore-public/downloads.caddy` 只列 201 与历史 0.2.93；
  未公证的构建 200 已从白名单和服务器删除，避免用户下到会被 Gatekeeper 拦的包。

## 回滚

```sh
cd /opt/medcore/releases/medcore-production-deploy-20261120
docker compose -p medcore -f compose.production.yaml --env-file /etc/medcore/production.env up -d
```

镜像标签 `medcore-api:rollback-20261121` 为升级前快照；数据卷未改动。
