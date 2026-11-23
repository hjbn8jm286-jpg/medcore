"""邮件相关运维命令。

三条命令分别对应产品要求里的运维面：
- `mail-policy`：检查 SPF / DKIM / DMARC（只读 DNS，不发信）。
- `email-provider-status`：看已配置通道与「真实投递验证」状态。
- `email-provider-verify`：对单个通道做一次真实投递测试，成功后登记；
  默认 **dry-run**，必须显式 `--send` 才会真的发信。
"""

import os
import time

import click

from email_delivery import (EmailService, OutgoingEmail, ProviderError, configured_providers,
                            _optional)
from mail_policy import MailPolicy, dns_resolver


def _sender_domain():
    for name in ("SMTP_FROM", "RESEND_FROM", "ALIYUN_DM_FROM"):
        value = _optional(name)
        if value and "@" in value:
            return value.split("@")[-1]
    return None


def register(app, db, transaction, digest, limit):
    @app.cli.command("mail-policy")
    def mail_policy_command():
        domain = _sender_domain()
        if not domain:
            raise click.ClickException("未配置发件人地址（SMTP_FROM / RESEND_FROM / ALIYUN_DM_FROM）")
        resolver = dns_resolver()
        if resolver is None:
            raise click.ClickException("缺少 DNS 解析依赖：请安装 requirements.txt 中的 dnspython")
        # 期望通道取自当前配置：只配了阿里云时，SPF 里没有 resend 不应报错。
        providers = tuple(provider.name for provider in configured_providers())
        issues = MailPolicy(resolver).check(domain, expected_providers=providers)
        for issue in issues:
            click.echo(f"[{issue.level}] {issue.code}: {issue.message}")
        if not issues:
            click.echo("未发现问题。")
        if MailPolicy.blocking(issues):
            raise SystemExit(1)

    @app.cli.command("email-provider-status")
    def status():
        configured = [provider.name for provider in configured_providers()]
        click.echo("已配置通道: " + (", ".join(configured) or "无"))
        verified = {row[0]: (row[1], row[2]) for row in db().execute(
            "SELECT provider,verified_at,recipient FROM email_provider_verification")}
        if not verified:
            click.echo("尚未完成真实投递验证；在 EMAIL_REQUIRE_VERIFIED_PROVIDERS=1 下不会正式发信。")
        for name in sorted(verified):
            stamp, recipient = verified[name]
            click.echo(f"  {name}: 验证于 {time.strftime('%Y-%m-%d %H:%M', time.localtime(stamp))}，收件人哈希 {recipient[:12]}…")
        for name in configured:
            if name not in verified:
                click.echo(f"  {name}: 未验证（正式发送会被跳过）")

    @app.cli.command("email-provider-verify")
    @click.argument("provider")
    @click.argument("recipient")
    @click.option("--send", is_flag=True, help="真正发送测试邮件；不加则只做 dry-run")
    def verify(provider, recipient, send):
        chosen = [item for item in configured_providers() if item.name == provider]
        if not chosen:
            raise click.ClickException(f"未配置通道 {provider}（检查 ALIYUN_DM_* / RESEND_* 环境变量）")
        if not send:
            click.echo(f"dry-run：将用 {provider} 向 {recipient} 发送一封测试邮件。"
                       f"确认后重跑并加 --send。")
            return
        # 验证阶段绕过守卫，只走指定通道。
        service = EmailService(chosen,
                               audit=lambda row: None,
                               recipient_hash=lambda value: digest("mail:" + value))
        service.send(OutgoingEmail(to=recipient, subject="MedCore 邮件通道测试",
                                   text="这是一封通道验证邮件，用于确认发信配置可用。", purpose="verify"))
        db().execute("INSERT OR REPLACE INTO email_provider_verification VALUES(?,?,?)",
                     (provider, int(time.time()), digest("mail:" + recipient)))
        click.echo(f"{provider} 投递成功，已登记为已验证通道。")
