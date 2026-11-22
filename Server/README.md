# MedCore 账号服务

在部署机的 Python 虚拟环境安装 requirements.txt，设置以下环境变量，在 Server 目录运行 gunicorn account:app。反向代理对外提供 HTTPS，并限制请求体和请求速率。数据库文件保存在服务账号独占目录。

- MEDCORE_AUTH_SECRET 为独立随机密钥，至少 32 字节。MEDCORE_AUTH_DB 为持久化 SQLite 路径。
- SMTP_HOST、SMTP_PORT、SMTP_USER、SMTP_PASSWORD、SMTP_FROM 用于 TLS 投递验证码。国际化邮箱需要邮件服务商支持 SMTPUTF8。配置发件域名的 SPF、DKIM、DMARC。
- APPLE_CLIENT_ID 为 macOS App 的 Apple 客户端标识，APPLE_TEAM_ID、APPLE_KEY_ID、APPLE_PRIVATE_KEY_FILE 用于服务端与 Apple 交换授权码。私钥留在服务器。
- 验证码首次登录建立账户，可在验证邮箱后设置密码。验证码有效十分钟，每次签发仅能成功使用一次。会话有效三十天，数据库仅保存会话令牌的带密钥摘要。同步后端鉴权应匹配 sessions.hashed、失效时间与 account。
- 客户端设置中的 HTTPS 服务器地址指向此服务。使用 python -m unittest test_account 运行隔离数据库和模拟邮件投递的测试。

已登录邮箱账户可通过 /v1/auth/apple/link 显式绑定 Apple 凭证，需同时提交有效 MedCore Bearer 会话与 Apple 一次性授权码。已属于其他账户的 Apple 身份会返回 409；服务端按 Apple sub 建立唯一关系。

## 社区投稿与审核

登录用户可从私人题目详情或私人知识点编辑页提交本条内容和来源授权。审核员使用部署主机的命令行。投稿人没有审核接口。线上启用前，对每个已发行的公共 SQLite 章节执行 `flask --app account index-public 章节.sqlite` 建立官方内容指纹索引。以后发行官方章节时同步更新该索引。

运行 `flask --app account review-queue` 查看待审正文及来源。核对医学内容、教材版本、章节和公开授权后，执行 `flask --app account review-submission 投稿ID approve --reviewer 审核员 --reason 审核依据 --subject anatomy --textbook-id 教材版本UUID`。驳回使用 `reject` 并记录原因。审核工具需要服务器操作权限。

发布时使用 MEDCORE_RELEASE_DIR 保存不可变的公共章节版本。MEDCORE_PUBLIC_BASE_URL 是客户端可达的 HTTPS 服务根地址。MEDCORE_PUBLISHER_KEY_FILE 指向仅发布进程可读的 Base64 编码 Ed25519 原始 32 字节私钥，客户端设置中固定对应公钥。社区精选章节与官方章节分别存储。当前在线目录协议每门课程返回一个教材版本。更换签名密钥须同步更新客户端信任的公钥。

## macOS 远程公告

在 Apple Developer 中为 `app.medcore.mac` 的 App ID 开启 Push Notifications，重新生成匹配的 macOS 描述文件。设置构建环境变量 `MEDCORE_APPLE_PROFILE` 和 `MEDCORE_SIGNING_IDENTITY` 后运行 `sh scripts/build-app.sh`。脚本从描述文件读取 `com.apple.developer.aps-environment`。用 `codesign -d --entitlements :- MedCore.app` 核对成品的 development 或 production 环境。面向网站下载的版本仍走现有 Developer ID 签名及公证流程。

在账号服务的虚拟环境安装本目录的 requirements.txt，部署更新后的 `account:app`。由投递进程读取 `MEDCORE_APNS_TEAM_ID`、`MEDCORE_APNS_KEY_ID` 和 `MEDCORE_APNS_KEY_FILE`。最后一项是服务器上仅投递进程可读的 APNs .p8 文件路径。服务器需要能通过 HTTP/2 访问 Apple APNs。

用户在设置中保存 HTTPS 服务地址，再打开「通知 → 接收新教材等公告」。客户端使用本机钥匙串中对此服务器独有的订阅凭据登记该设备当前的 APNs token 和环境。退出订阅会撤销系统登记与服务端订阅。离线退订保留待处理请求，联网后重试。点公告进入教材资源库。

运营命令从 Server 目录执行。

1. 为本次公告生成并保留一个 UUID，运行 `flask --app account announce --id <UUID> --environment development --title "新教材上线" --body "打开教材资源库查看新版目录。"`。此步只将该环境中当时已订阅的设备加入队列。重复运行相同 ID 和内容不会再次排队。
2. 在服务端定时运行 `flask --app account deliver-announcements --batch 200`。生产公告显式使用 production 环境。发送进程复用 HTTP/2 连接与 JWT，遇到限流或临时错误会延迟重试。过期公告停止投递。用户退订会删除待投递记录。
3. 用 `flask --app account announcement-status <UUID>` 查看 pending、accepted、rejected 与 expired 的数量。accepted 表示 APNs 接受了请求。终端是否展示还取决于系统通知权限与专注模式。

本地联测使用 `python -m unittest test_announcements`，所有收件设备及 Apple 响应均为测试替身。

## Optional native Google login

See [Google Desktop OAuth setup and account-linking semantics](../docs/google-login.md).
The feature is off unless the server and signed macOS app carry the same real
`MEDCORE_GOOGLE_DESKTOP_CLIENT_ID` (Google client type **Desktop app**). It uses
external-browser loopback code + S256 PKCE, not a Web/iOS client or a client secret.
Google users get existing MedCore sessions/private-sync permissions. Matching an
email never links accounts; linking requires an explicit action in a live account.

题目来源或解析需要补充时，用 `review-submission 投稿ID request-changes --reviewer 审核员 --reason "请注明教材版次和页码，并解释选项 B"` 退回。投稿人在「个人管理 → 我的投稿」修改来源或解析，重新确认授权后沿用原编号送审。审核员从 `review-queue` 查看当前 revision 和历次送审文本，复审时传 `--revision 当前版本号`。每次决定都保存当时的内容、来源、意见和审核员。签名发布仍由服务器审核员执行。
