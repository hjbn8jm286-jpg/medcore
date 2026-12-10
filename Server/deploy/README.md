# Deployment preparation — not yet deployed

This folder does not contain an issued certificate, SMTP credentials, a domain, or a running production service. It must not be described as a completed launch. No real email has been sent by validation.

## Required operator inputs

- A real public domain and a server you control; DNS A/AAAA must point to that server. Allow inbound TCP 80/443. Remove stale AAAA records. This source does not identify an existing hosting or SMTP provider.
- A verified SMTP sender/domain, provider host and username, and password from that provider. Configure SPF, DKIM and DMARC with the provider. SMTP SSL/465 and STARTTLS/587 are supported with system certificate validation; plaintext and TLS verification bypasses are forbidden.
- Durable storage with host/volume encryption and an encrypted backup policy. This app uses ordinary SQLite, **not** SQLCipher; Docker named volumes alone do not encrypt private records at rest. Do not claim storage encryption is implemented by HTTPS.
- A strong random server auth secret. Keep it stable across restarts; rotating it invalidates sessions/cursors. Store actual values in `deploy/secrets/auth_secret` and `deploy/secrets/smtp_password`, not in source, chat, or the example file. Restrict server-host access and secret file permissions appropriately for container UID 10001. Never commit secrets.
- For Apple login separately: APPLE_CLIENT_ID, APPLE_TEAM_ID, APPLE_KEY_ID, APPLE_PRIVATE_KEY_FILE. The project docs name the macOS app ID `app.medcore.mac`. Apple Developer entitlements, signing identity, profile and key provisioning are not replaced by a web TLS certificate. Missing Apple server configuration returns 503 rather than pretending it is configured.

## Operator deployment, after authorization

1. Copy `production.env.example` to `production.env`, replace placeholders, and provision the two secret files securely on the server. No production values are supplied here.
2. From this directory run `docker compose --env-file production.env config` to inspect the resolved config locally (do not paste secrets into chat).
3. Run the preflight in the deployment environment. Container startup runs it before starting Gunicorn. It performs offline configuration checks only; it does not send email or issue certificates.
4. After confirming domain, server, firewall, storage encryption and costs, `docker compose --env-file production.env up -d --build` would start the services. This command has NOT been run as part of this delivery.
5. Caddy is configured with the ACME issuer only (no internal/self-signed fallback) and requests/renews a genuine publicly trusted certificate. Its `/data` and `/config` volumes persist account/certificate state. Keep them and the private-data volume across upgrades. Do not use `down -v` in production. Certificate issuance requires correct DNS and public reachability; no self-signed/fake certificate is provided.
6. Verify HTTPS `/healthz`, the certificate hostname/chain and renewal, and one authorized email login using a real recipient the user approves. Verify SPF/DKIM/DMARC results. Test a second device and account isolation before enabling actual users.

API port 8000 is not published. Only Caddy terminates public HTTPS. `MEDCORE_BEHIND_PROXY=1` trusts exactly the last proxy hop for rate-limit client IPs; do not expose that API port directly. Body size is limited at both proxy and app. Secret `_FILE` settings reject simultaneous plaintext env values. Request bodies, tokens and email codes are not access-logged.

The Python dependency lock records versions used in local testing. Docker build/Compose runtime, external SMTP delivery, ACME issuance/renewal, DNS and encrypted production storage still require real-environment verification. Caddy directive reference: https://caddyserver.com/docs/caddyfile/directives/request_body .

For native Mac Apple login, use the same explicit bundle ID in the developer portal, signed app, and API. Enable Sign in with Apple on the primary App ID, generate the appropriate Mac provisioning profile, and configure an Apple sign-in key for that primary App ID. Set APPLE_TEAM_ID, APPLE_KEY_ID and APPLE_SIGNIN_KEY_PATH in the deployment environment. The private key must be readable by the API service user. Use `docker compose -f compose.yaml -f compose.apple.yaml config --quiet` to validate and the same pair of files for deployment. The override mounts the private key read-only. For a build that must support Apple login, set MEDCORE_REQUIRE_APPLE_SIGNIN=1 with MEDCORE_APPLE_PROFILE and MEDCORE_SIGNING_IDENTITY.

### 可选：DeepSeek 投稿初审

默认关闭。只有用户明确勾选后新提交的题目（以及重新勾选后提交的每个新修订版本）才可能进入初审。现有投稿、不勾选的投稿和知识点投稿保持原有人工流程。先精确查重，再只发送核对所需的题目字段和最多四段匹配教材摘录；来源与授权说明、账号、私人题库和学习记录不会外传。没有同版教材章节摘录、可能含个人识别资料、服务出错、超出日额度或引用不成立，均保留人工处理。初审不代表医学验证、不确认版权，也绝不会发布；发布仍由后台审核员操作。

1. 由有权限的维护者准备**仅限明确获准交给模型服务的短摘录**，复核版次、章名、真实页码和定位，写入 `deploy/review/excerpts.json`。不要复制完整教材或扫描件。结构如下（这些值仅演示格式，不可作为医学来源）：

   ```json
   {"schemaVersion":1,"excerpts":[{"id":"sample-1","editionID":"example-edition","textbook":"教材目录标题","chapter":"教材章节原名","locator":"实际页码和小节来源","page":12,"text":"已授权且逐字核对的原文片段"}]}
   ```

   `editionID` 对应桌面投稿的 `catalogEditionID`（例如 ISBN），不是发布目录的服务器 UUID。没有确认页码则省略 `page`；引用页码须对应此版实际阅读页。可用至少 8 个字、最多 600 字的短片段；不要留重复 ID。将证据文件设为只读，计算 SHA-256 并通过 Compose 的变量来源设置 `MEDCORE_DEEPSEEK_EVIDENCE_SHA256`。修改摘录须重新核验并更新固定摘要。
2. 提供专用于服务器、可限制额度的 DeepSeek API Key，以只读 secret 文件 `deploy/secrets/deepseek_api_key` 挂载（需允许容器 UID 10001 读取）。不要从桌面钥匙串提取，不在日志或版本库保存。可指定服务账户可用的 `MEDCORE_DEEPSEEK_MODEL`，并以 `MEDCORE_DEEPSEEK_DAILY_LIMIT` 限制每天 UTC 发送次数（默认 50；失败请求也计数，不自动重试）。
3. 完成测试且授权部署后，在 `Server/deploy` 以 `docker compose -f compose.yaml -f deepseek-review.compose.yaml up -d --build` 同时启动 API 与单独的评审进程。两者使用同一数据库、固定的摘录文件和相同配置。非容器部署可在配置相同的环境中用进程管理器运行 `flask --app account process-ai-reviews --watch`。
4. `GET /v1/contributions/ai-review-capability`（需登录）仅在配置可用时返回 `{"enabled":true}`。上线前用自编的合成题、明确勾选、可验证的合成摘录检验请求与状态；不要用真实私人题测试。运营人员用 `flask --app account review-queue` 查看建议和教材定位，再按原有 `review-submission` 审核。不确定请求需查收件状态，不应自动重发。

验证后的原文定位仅从本机固定摘要的摘录清单读取，模型生成的定位或对不上摘录的引文不会入库。工作进程异常中断后，租约到期的项目需要人工审核，不会再次发送给服务商。

### 官网下载页和更新记录

官网从 `website/releases.json` 读取正式发布记录。每个构建登记一次，包含发布日期、用户能看到的变化、最低系统版本、安装包架构、格式和已核实的 SHA-256。将对应的已签名、公证且通过安装验收的原包放在 `public-mac/downloads/`。清单中构建号最大的版本显示在主下载按钮，之前的版本保留在更新记录。

在项目根目录运行 `python3 scripts/refresh-download-site.py` 更新待发布的首页和 Caddy 下载路径，再运行 `python3 scripts/refresh-download-site.py --check` 检查生成内容。两次操作均核对清单内所有文件的 SHA-256。页面模板位于 `website/index.template.html`。这些命令用于本地或测试环境。

生产发布按已批准的范围执行。新增安装包时，先放置并核验原包，再应用并验证新下载路径，最后替换首页。只改文案且下载路径相同时，可以单独替换首页。保留前一版页面及访问规则作为回滚副本。发布后匿名下载完整安装包，核对摘要及历史链接，并分别记录直连和经代理的结果。
