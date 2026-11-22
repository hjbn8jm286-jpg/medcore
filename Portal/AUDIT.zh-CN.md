# MedCore 官网发布基线审计

检查时间为 2026 年 11 月 21 日 20:36–20:39（北京时间）。检查范围覆盖当前 Mac 上的项目、生产域名、匿名 HTTPS 入口、正式发布包和既有验收记录。本次仅向生产发送 GET、HEAD 和 OPTIONS，请求中未使用用户凭证。

## 官网、下载与公网

| 检查 | 本次实际结果 |
| --- | --- |
| DNS | 本机 DNS 解析器查询官网及 api 子域的 A 记录，均得到 43.131.245.138。两个主机名的 AAAA 和 CNAME 查询均无记录。单个解析器的结果无法证明所有地区的传播情况。 |
| Web 与 API | 经本机已配置的代理，官网返回 200，实际 HTML 为中文 Mac 下载页，标出 0.2.93（110）。API 健康检查为 HTTP/2 200，正文为 {"status":"ok"}。TLS 验证正常，响应含 HSTS。 |
| 公开下载 | 匿名 HEAD 返回 200；再次从官网完整下载得到 19,414,896 字节，SHA-256 与官网及仓库正式清单一致。 |
| 私有接口 | 匿名访问登录方式、同步能力接口均得到 401。登录方式接口响应含 Cache-Control: no-store。 |
| 直连 | 在同一台 Mac 显式关闭代理并使用 IPv4，对官网首页、安装包、API 健康检查、登录方式、同步能力分别测试。五次均在建立 TCP 连接时超时，耗时 5.002–5.007 秒，未取得 HTTP 状态码。代理结果不能代表普通用户的直连体验。 |

官方安装包路径为 `/downloads/MedCore-0.2.93-110-universal.tar.xz`，摘要为 `441a1cb531ad27221af2e28b9bfa14f6a0fdab43ce8ac0f3fe7ec5752b1a9636`。下列信息均取自本次下载并解压的应用。

- 版本 0.2.93，构建 110，最低 macOS 14.0，包含 arm64 和 x86_64 两种架构。
- `codesign --verify --strict --all-architectures --deep` 成功。签名为 Developer ID Application，团队 ID 为 `3P3Y8A46T6`，应用标识为 `app.medcore.mac`。
- `xcrun stapler validate` 成功，Gatekeeper 评估为 `accepted / Notarized Developer ID`。

首尔腾讯云 Lighthouse 是现有源站。此前在两个公网出口复现无代理握手超时，腾讯云支持将问题初步归因于国际出口线路。截至本次检测，受影响网络的直连验收仍未通过。当前资料无法认定已经启用了 CDN。[生产验收记录](../Validation/mac-build-110-download.zh-CN.md) · [腾讯云工单](https://console.cloud.tencent.com/workorder/detail?ticketId=202611210895)

## 账号与同步的兼容边界

| 功能 | 工作区和生产的已核实行为 |
| --- | --- |
| 邮箱密码、验证码、Apple 登录 | 现有 Flask 账号服务签发同一用户数据库的会话。正式服相应路由的 OPTIONS 均返回 200 并声明 POST。既有签名 Mac 客户端已跑通真实 Apple/邮箱绑定、重新登录和解绑；网页自身仍须独立验收。 |
| Apple 网页回调 | 现有正式回调接收 Apple 的表单，返回原生客户端的 medcore://apple-login；授权码兑换匹配固定回调 URI。完整网页登录需要独立绑定浏览器发起的 state/nonce，再通过原账号服务兑换身份。配置或扩展回调时保留原有 Mac 路径及既有 Apple 身份映射。 |
| 权限与资料 | 工作区的 GET /v1/auth/methods 返回当前用户的永久 ID、邮箱和 Apple 绑定状态。导出路由按已认证用户及请求 userID 核对归属。网页接入需从已验证会话获得用户 ID。 |
| 设备与同步 | POST /v1/auth/device 登记同步设备；GET /v1/private-sync/capabilities 返回协议、实体、兼容设备等能力。基线 API 没有已登录设备会话列表或单设备撤销端点，也没有浏览器可直接使用的最后一次成功同步时间。注册时间、网络连通和同步成功是三个不同的事实。 |
| 旧版服务差异 | 本次经代理 OPTIONS /v1/auth/session/renew、/v1/private-library 均为 404。工作区已有对应实现。官网若接到旧生产后端，应显式处理登录到期和能力缺失。 |
| 导出与删除 | 正式服对 /v1/account/export、/v1/account/delete 的 OPTIONS 均声明 POST。测试未读取生产私人记录，也未执行生产删除。工作区导出按游标分页；删除会检查用户、确认值及密码或近期认证。新网页入口要在隔离账号上验证。 |

测试环境复用现有 MedCore 账号服务和用户标识，将账号、私有文件和管理角色指向各自的测试存储。独立门户可保存反馈、内容草案和审计事件。邮箱地址可能更换或采用 Apple 隐藏邮箱，任何跨端账户关联都从现有认证后的永久 ID 出发。生产域名、凭据、数据库和支付配置未在本次审计中变更。

## 技术栈与服务边界

当前公开站由 Caddy 提供静态文件，另一虚拟主机反向代理 Flask API；Swift 客户端独立使用该 API。仓库的 Web/dist 另含简版答题页面。发行内容已有 website/releases.json 和 refresh-download-site.py 管理。直接复制安装包、增加一个用户表或把答题客户端移入官网都会引入新的数据所有权问题。

| 方案 | 项目代价与适用范围 |
| --- | --- |
| 复用 Caddy、既有发布清单和 API | 公共页面可在构建时输出中英文 HTML；账户和受保护管理操作由服务端处理。可沿用原站证书、目录和安装包校验，缩小首次切换范围。 |
| Next.js、TypeScript、Tailwind、shadcn/ui、next-intl | 适合需要复杂服务端渲染和多语言管理的长期门户。整套替换原站会增加 Node 运行时、依赖升级及缓存/会话协调成本。采用 TypeScript 构建客户端与独立后端接口，也可逐步引入相关库。 |
| Motion、Playwright、Vitest、Docker | 动画可先用 CSS 并尊重系统减少动态设置。Playwright 可覆盖双语导航、主题、下载、登录和角色边界；单元测试应复用各语言原有工具链。仓库提供 Docker Compose，测试机本轮未发现 Docker CLI，容器真实启动需在有 Docker 的独立环境验证。 |

## 上线、回滚与恢复条件

1. 用隔离账号和独立数据库验收测试域名。生产配置、Apple 回调、数据库迁移和收费资源分别列出差异，取得批准后切换。公网直连另行验收。
2. 以官方清单内的精确文件路径放行下载，先部署经签名、公证、SHA-256 校验的不可变安装包，再更新页面。保留旧发布包。正式首页、历史版本链接、完整包摘要和匿名私有接口状态均需在发布后复查。
3. 发布前保留当前静态站、Caddy 配置及服务镜像版本；有数据库变更时，先将备份还原到独立路径，校验完整性、约束、关键行数及文件摘要，通过后才能执行迁移。目录中存在备份脚本本身不能证明可恢复。
4. 网页回滚优先切回上一版静态目录、Caddy 配置及门户服务；保留账号数据库、证书卷与私人文件卷。若涉及数据结构，依据实测的迁移兼容性回滚；整库恢复会覆盖回滚点之后的写入，须另行确认并处理增量数据。
5. 将官网及 API 直连、完整下载摘要、已登录账户功能分开监测。日志不保存邮箱验证码、授权码、Cookie、密钥或私有文件名；服务端日志记录运行故障，管理审计记录谁在何时变更发布记录或反馈。真实用户的 Core Web Vitals 及长期可用性仍需在公开访问后采样。

## 复核入口

- 既有部署与备份配置见 [Caddyfile](../Server/deploy/Caddyfile)、[Compose](../Server/deploy/compose.yaml)、[部署说明](../Server/deploy/README.md)。
- 账号、Apple 登录和同步路由见 [账号模块](../Server/account.py) 与 [同步模块](../Server/private_sync.py)。
- 正式版本事实见 [发布清单](../Server/deploy/website/releases.json)。本报告记录审计时的基线；本次新增门户功能的运行结果以独立验收报告为准。
