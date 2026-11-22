# MedCore 官网运维

## 运行边界

本地测试站使用隔离的账号库与网站库。外部测试环境需要独立域名、TLS、测试邮箱投递配置和单独的数据库卷。真实 Apple 网页联测需要登记的 Services ID、准确的 HTTPS Return URL 和对应团队签名密钥。Apple 相关配置沿用账号服务；站点中没有 Apple 私钥。域名、证书、回调或有费用资源变更应由项目所有者先确认。

Portal/Dockerfile 使用项目锁定的 Python 依赖以及预编译的静态脚本，非 root 运行。Dockerfile.dockerignore 限定进入构建上下文的文件。compose.staging.yaml 使用单独项目名、卷和两个不同的文件密钥，网站只监听回环端口。可在具备 Docker 的测试主机按以下步骤启动：

```sh
cd Portal/ops
# 两个变量指向提前生成并保护好的独立随机密钥文件，权限应允许容器进程读取。
docker compose -f compose.staging.yaml config --quiet
docker compose -f compose.staging.yaml up -d --build
```

变量 PORTAL_STAGE_ACCOUNT_KEY、PORTAL_STAGE_SITE_KEY 必填。邮箱投递和 Apple 测试配置通过测试环境的 Compose 覆盖文件提供。已验证的本机启动方式见上一级 README。

## 接口与密钥

| 配置 | 所属服务和用途 |
| --- | --- |
| PORTAL_ORIGIN | 浏览器访问的完整官网来源，公开环境使用 HTTPS。对应表单来源校验、Cookie 和语言链接。 |
| PORTAL_API | 门户访问账号服务的内部地址。数据库与 Swift 客户端仍由现有账号服务管理。 |
| PORTAL_SECRET_FILE | 网站会话与令牌加密密钥文件，至少 40 个随机字符。轮换后网页用户需要重新登录。 |
| PORTAL_DB / PORTAL_RELEASES / PORTAL_DOWNLOADS | 可写网站数据库，以及只读的可信发布清单与安装包目录。 |
| PORTAL_ADMIN_IDS | 经核对的永久用户 ID，以英文逗号分隔。未设置时没有网站管理员。 |
| MEDCORE_APPLE_WEB_CLIENT / MEDCORE_APPLE_WEB_CALLBACK | 官网和账号服务必须匹配；默认沿用既有的 app.medcore.web 和 API 域名 Apple 回调。 |
| MEDCORE_APPLE_PORTAL_RETURN | 账号服务使用的受信任网站完成地址。测试服务设置为测试站的 /auth/apple/finish。正式地址为 https://getmedcore.com/auth/apple/finish。 |

原生客户端继续用原有状态格式回到 medcore://apple-login。网页授权的 state、nonce 在网站服务端保存十分钟，并与发起浏览器关联、一次消费。回调地址仅来自部署配置。账号服务已有的 SMTP、Apple 签名密钥只由测试或生产账号服务读取。关闭含请求查询参数的访问日志，尤其是 Apple 完成端点。网站页面设置来源策略，防止授权码在转跳时外传。

## 发布与维护

1. 检查 macOS 构建、签名团队、公证、最低系统版本、两种架构和完整 SHA-256。保留原有可下载文件。向可信清单追加双语更新记录，未发布构建显式设置 public 为 false。
2. 在只读挂载上更新清单和安装包，重新启动候选门户；它会核对每个文件的 SHA-256，若缺包或摘要不符则拒绝启动。管理页可以发布、撤回或调整说明，并保留审计记录。只有已公开且在清单中的精确路径接受匿名下载。
3. 每次更新执行双语匿名下载检查。下列命令要求候选站公开本次要验证的版本，另外应将返回版本号与目标发布号核对。可复用既有官网定期维护任务。旧版静态首页生成脚本仅用于原部署及回滚。
```sh
python Portal/ops/check_download.py http://127.0.0.1:51840 --direct --mac-signature
```
4. 测试域名验收须覆盖真实 Apple 授权回到原 User ID、真实收信、普通用户与管理员、实际独立网络直连、文件摘要、读屏器及移动设备。测试通过并获得明确批准后，把候选门户加入 Caddy 的私有服务网络，替换官网主机块（见 Caddyfile.site）。保留原有 API 域名及 Mac 更新路径，沿用现有 DNS 和 TLS。生产运行所需的新接口应逐项比对后端版本，避免将工作区其他数据库迁移一并带入。
5. 对外使用 /healthz 检查门户数据库，单独检查账号服务 /healthz、两种语言首页、真实匿名下载及完整摘要。管理员可在后台查看账号服务连通状态、官网收到的服务错误和审计事件。真实用户 Web Vitals 及独立区域持续可用性需在批准后从相应环境采集。

## 备份与回滚

使用现有 Server/deploy/backup_sqlite.py 对网站库、账号库分别做在线备份；它会还原进临时空库，进行完整性、外键及逻辑内容比对，拒绝覆盖已有备份。生产备份与安装包清单、只读资源、网站密钥、基础镜像版本应按访问权限分别保存，密钥与数据库备份分别保管。真实库操作需先得到授权。

回滚时恢复前一版 Caddy 主机块、网站镜像和对应静态发布清单，保留门户数据卷以便重试，逐项检查旧下载、API 健康与账号登录。回滚仅限可执行文件和路由。若需要恢复整库，应先保全回滚点之后的新写入，单独取得同意。此版本的账号概览和撤销接口使用既有表。网站自身首次启动只创建独立网站库。
