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
   当前测试清单为 `Portal/ops/stage-releases.json`（Mac）与同目录 `platform-releases.json`（Windows/Linux）。Mac 构建使用审核通过的正式 URL 和中英文更新说明。Windows/Linux 各安装包须填写准确的文件名、架构、字节数及完整 SHA-256，并把相同文件放入只读下载目录。清单和文件须一并就绪后重启候选服务。
   检查器比对中英文首页与下载页的主下载、更新记录中的 Mac 历史链接及两种语言的全部安装包，随后匿名下载并核对字节摘要。在 Mac 上运行 `Portal/ops/verify.sh` 将同时验证两种处理器架构、签名团队、Apple 公证和 Gatekeeper。
4. 测试域名验收须覆盖真实 Apple 授权回到原 User ID、真实收信、普通用户与管理员、实际独立网络直连、文件摘要、读屏器及移动设备。测试通过并获得明确批准后，把候选门户加入 Caddy 的私有服务网络，替换官网主机块（见 Caddyfile.site）。保留原有 API 域名及 Mac 更新路径，沿用现有 DNS 和 TLS。生产运行所需的新接口应逐项比对后端版本，避免将工作区其他数据库迁移一并带入。
5. 对外使用 /healthz 检查门户数据库，单独检查账号服务 /healthz、两种语言首页、真实匿名下载及完整摘要。管理员可在后台查看账号服务连通状态、官网收到的服务错误和审计事件。真实用户 Web Vitals 及独立区域持续可用性需在批准后从相应环境采集。

## 正式站公开页面的更新

自 2026 年 11 月 28 日起，getmedcore.com 的公开静态页面从已验收的门户模板和本机已校验的发行包生成。中英文首页、功能页、教材、练习、AI、下载、更新记录、路线图、帮助、隐私及条款共 22 页。网页账户及后台仍在隔离站验证；原客户端与账号服务继续使用原入口。

1. 新发布包先按现有流程完成公证、正式包与更新清单核验，再将已公开的版本记录和双语说明同步至门户清单。执行 `python Portal/ops/public-site/export.py <新目录>` 生成 HTML 和摘要。导出在临时库中运行，只处理明确列出的页面，并随内容寻址的资源目录保存可用的本地字体和许可证。
2. 将 `routes.caddy` 和 `verify.py` 复制至导出目录，制作包含 `pages`、`assets`、`manifest.json`、`routes.caddy`、`verify.py` 的 tar。把 tar 作为标准输入，在现有网站主机执行 `bash prepare.sh <tar的SHA-256>`。保留回显的候选目录。预演使用与生产相同的 Caddy 镜像、逐路径访问规则以及只绑定回环端口的临时 HTTPS 容器。
3. 获得本次上线批准后执行 `bash activate.sh <候选目录>`。脚本使用既有发布锁，在发布前核对旧路由、政策与更新元数据，静态内容更新仅原子切换版本指针，新页面无需重启服务即可生效。首次启用新路由或改变配置时才重新启动 Caddy，并等待网站与账号健康检查通过；服务器内验收失败会自动还原。成功后从外网运行 `python verify.py <manifest.json>` 再从浏览器检查两种语言的页脚、字体及手机下载入口。归档本次候选目录、其原配置及新旧指针。需要恢复上一版本时，在检查后执行 `bash rollback.sh <候选目录>`；它先核对当前版本、旧下载元数据、配置和指针，防止覆盖后续发布。
4. 每次发新版均须重新生成上述门户并核对首页、下载页及记录上的最新版本。旧静态站的 `index.html` 保留作历史回滚材料，单独替换该旧文件无法更新新门户。两条历史隐私链接 `/trust/privacy.html`、`/en/trust/privacy.html` 按既有流程与新语言页面同步核对。

## 备份与回滚

使用现有 Server/deploy/backup_sqlite.py 对网站库、账号库分别做在线备份；它会还原进临时空库，进行完整性、外键及逻辑内容比对，拒绝覆盖已有备份。生产备份与安装包清单、只读资源、网站密钥、基础镜像版本应按访问权限分别保存，密钥与数据库备份分别保管。真实库操作需先得到授权。

回滚时恢复前一版 Caddy 主机块、网站镜像和对应静态发布清单，保留门户数据卷以便重试，逐项检查旧下载、API 健康与账号登录。回滚仅限可执行文件和路由。若需要恢复整库，应先保全回滚点之后的新写入，单独取得同意。此版本的账号概览和撤销接口使用既有表。网站自身首次启动只创建独立网站库。
