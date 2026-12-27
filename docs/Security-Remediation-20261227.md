# getmedcore.com 安全整改说明（2026-12-27）

本次只改仓库中的兼容实现与部署配置，不覆盖现网数据，不删除旧同步记录，不关闭现有下载与登录。

## 已在源码落地

- 私人同步载荷与资料库文件：配置 `MEDCORE_DATA_KEY` 后对新写入做 AES-GCM 加密；旧明文仍可读。
- Founder 结账前按账号预留名额，售罄后不再发放结账地址。
- API Caddy 安全头、HTTP 隐藏 `Server`、JSON 错误页。billing 主机配置放在 `Server/deploy/billing-host.caddy`，确认证书与 Cloudflare SSL 模式后再导入。
- 隐私政策补充 Cloudflare、CREEM 与静态加密说明。
- Windows 签名脚本：有证书才签名，无证书保持现有未签名流程。

## 2026-12-27 现网已落地

在保留现网计费 overlay、账号库和下载包的前提下，已完成：

- 生产 API 镜像改为 `medcore-qa:billing-20261227-security-v1`，由现网 `billing-20261226-hardened-v1` 叠加兼容补丁，未替换计费树。
- 已生成并挂载 `MEDCORE_DATA_KEY`；新写入加密，升级前 755 条同步记录仍为明文可读。账号 9、同步记录数未变。
- Founder 结账前预留名额；`founder_holds` 表已创建。
- API 未授权错误改为 JSON；Caddy 补齐 API HSTS `includeSubDomains`、COOP/CORP，HTTP 308 不再泄露 `Server`。
- 官网隐私政策与 `security.txt` 已更新；J-Chat `connect-src` 仍保留 `https:`。
- billing 网关本机 `/` 与 `/healthz` 返回稳定 JSON；公网隧道仍只发布 `/v1/billing/webhook`，未签名回调继续 401。

回滚材料在 `/opt/medcore/backups/20261227-security/`。不要对生产执行 `docker compose down -v`。数据密钥丢失后，回滚旧镜像也无法读取已加密的新记录。

## 仍不能在本机强切的事项

1. 将 `api.getmedcore.com` 接入 Cloudflare 代理。切过去之前不要把源站 80/443 锁成仅 Cloudflare，否则现网客户端会中断。本机没有可用的 Cloudflare DNS 凭据。
2. SSH 密码登录已关闭，但仍保持密钥登录和 22 端口，避免切断现有运维路径。
3. Windows EV / Authenticode 证书需要另行购买后，再设置 `MEDCORE_WINDOWS_CERT_THUMBPRINT`。
4. CAA 建议只保留实际使用的 Let’s Encrypt；需在 DNS 控制台修改。
5. J-Chat 网页试用必须连接用户自配的 HTTPS 模型地址，因此该页 `connect-src` 仍需保留 `https:`。
6. 公开页 CSP 继续保留 Cloudflare Insights 源，避免边缘注入统计脚本时页面功能受影响。
7. 专用安全邮箱尚未建立，`security.txt` 继续使用现有联系邮箱。
8. 源站 HSTS 已写入 preload 指令，但不要在未评估子域 HTTPS 覆盖前向浏览器 preload 列表提交。

## 回滚

- 去掉数据密钥并回滚 API 镜像后，已加密的新记录将无法读取。回滚前先保留密钥。
- Founder 预留表可留在库中，过期记录会被忽略。
- Caddy 可恢复上一份配置；不要对生产执行 `docker compose down -v`。
