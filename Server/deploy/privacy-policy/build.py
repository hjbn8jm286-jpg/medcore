"""Build the public MedCore privacy pages from verified publisher details."""
from datetime import date
from html import escape
from pathlib import Path
import argparse
import re

ZH = [
("适用范围与运营方", "本政策适用于由 {owner} 运营的 MedCore 官网及 Windows、macOS、Linux 桌面客户端的官方服务。不同平台和版本提供的功能可能不同。"),
("本机文件与学习数据", "应用可读取你主动选中的教材、图片和导入文件，用于预览、导入和学习。仅打开本地教材不会把该文件上传。作答记录、错题、收藏、笔记及私人题库和知识点通常先保存在本机。你自行导出的文件与备份由你保存和管理。"),
("账号、邮件与云同步", "注册或登录时，我们处理邮箱、账号标识、验证请求和会话信息，用于验证身份、维持登录和防止滥用。如果设有密码，服务器保存密码哈希。验证码通过邮件投递服务发送，投递方会处理收件地址及邮件内容。使用 Apple 登录时，你会进入 Apple 的授权流程，MedCore 使用授权返回的标识及提供的邮箱（如有）识别账号。启用同步时，服务处理设备标识、同步状态及该版本支持的学习记录；如开启私人资料同步，还会处理你选择同步的文件和相关元数据。关闭同步不会删除已上传的资料。官方账号与同步服务部署在韩国首尔的腾讯云。付费结账由 CREEM 处理，CREEM 会处理结账邮箱、支付状态和订单信息；MedCore 不保存完整银行卡号。"),
("可选 AI 与公共题库投稿", "使用 AI 时，问题、相关题干、选项、解析、教材片段或你附加的内容会按功能发送给所选模型服务商。以 DeepSeek 为例，你配置的 API 密钥在 HTTPS 请求的认证头中发给 DeepSeek；该密钥不会作为学习记录同步至 MedCore。你可不启用 AI，亦可在设置中清除密钥。不要提交患者识别信息或未经授权的资料。若所用版本支持公共题库投稿，主动投稿时会发送题目、来源及授权说明；内容可能交由审核，并在通过后成为公共题库内容。投稿不是私人同步。"),
("官网、下载与更新", "访问官网、下载或检查更新时，服务会处理请求所需的网络地址和请求信息，用于传输内容、维护服务与防止滥用。官网通过 Cloudflare 传输和防护，Cloudflare 会处理访问所需的网络地址与请求信息。检查更新不需要上传本机作答、笔记或教材。"),
("保存、安全与请求删除", "本机资料由你管理，卸载应用或退出账号并不等于删除本机和云端数据。账号及同步数据会在提供服务所需期间保存，或在适用法律要求的期限内保留。确认删除服务器账号后，服务会移除关联的在线账号、会话及同步记录；历史账号数据库备份按每日轮换清理，超过 14 天的备份会在轮换时删除。你可按客户端提供的选项导出资料、关闭同步或管理本机数据。支持账号数据管理的版本可在「设置 → 账号与同步 → 账号数据」请求导出或删除；没有该入口时，请联系下方邮箱。官方服务使用 HTTPS 传输，限制服务端数据的访问。服务器在配置数据密钥后，会对新写入的同步记录和私人资料做应用层加密保存；升级前已保存的数据仍可读取。第三方服务、你配置的其他服务器或平台云盘各有自己的数据管理规则。"),
("你的权利与联系方式", "你可以通过 {email} 查询、复制、更正或请求删除个人信息，撤回适用的同意，或提出隐私投诉。请说明使用的平台、账号邮箱及希望处理的事项，不要发送密码、验证码、API 密钥或完整教材。为保护账号，我们可能先核实身份。政策变更会在本页标注更新日期。")
]
EN = [
("Scope and publisher", "This policy covers the MedCore website and official services for its Windows, macOS and Linux desktop apps, operated by {owner}. Features may vary by platform and version."),
("Local files and study data", "The app accesses textbooks, images and other files you choose to preview or import. Simply opening a local textbook does not upload the file. Attempts, mistakes, bookmarks, notes, private questions and knowledge points are generally saved on your device first. You manage files and backups you export."),
("Accounts, email and cloud sync", "For registration or sign-in, we process your email address, account identifiers, verification requests and session information to authenticate you, keep you signed in and prevent abuse. If you set a password, the server stores a password hash. Email delivery providers process recipient addresses and message content to send verification emails. If you choose Sign in with Apple, Apple handles authorization and MedCore uses the returned identifier and, if provided, email address to identify the account. If you enable sync, the service processes device identifiers, sync state and study records supported by your version. If you enable private file sync, it also processes the files you choose to sync and related metadata. Disabling sync does not remove previously uploaded data. The official account and sync services are hosted on Tencent Cloud in Seoul, South Korea. Paid checkout is handled by CREEM, which processes the checkout email, payment status and order information. MedCore does not store full card numbers."),
("Optional AI and public question submissions", "When you use an AI feature, your request and relevant material, such as question text, answer options, explanations, textbook excerpts or material you attach, are sent to the selected model provider. For DeepSeek, the API key you configure is sent to DeepSeek in the HTTPS authorization header; it is not synced to MedCore as a study record. You can leave AI disabled or remove the key in settings. Do not submit identifiable patient information or content you lack permission to share. If your version supports public question submissions, submitting a question sends its content, source and permission information for review. Approved content may become part of the public question bank. Submission is separate from private sync."),
("Website, downloads and updates", "When you visit the website, download the app or check for updates, the service processes network addresses and request information needed to deliver content, operate the service and prevent abuse. The website is delivered and protected through Cloudflare, which processes network addresses and request information needed for that delivery. Update checks do not require uploading your study answers, notes or textbooks."),
("Retention, protection and deletion", "You control local study files. Uninstalling the app or signing out is not the same as deleting local or cloud data. We retain account and sync data as needed to provide the service or as required by applicable law. Confirming account deletion removes associated live account, session and sync records. Account database backups are rotated daily; backups older than 14 days are removed during rotation. Use the controls available in your app to export data, disable sync or manage local files. On versions with account data controls, use Settings → Account & Sync → Account Data to request an export or delete your server account; otherwise contact us below. Official services use HTTPS and restrict access to server data. After a server data key is configured, newly written sync records and private files are stored with application-layer encryption; data saved before that upgrade remains readable. Third-party providers, custom servers and platform cloud drives have their own data practices."),
("Your rights and how to reach us", "Contact {email} to request access, a copy, correction or deletion of personal information, to withdraw applicable consent, or to raise a privacy concern. Include your platform, account email and what you want us to do. Do not send passwords, verification codes, API keys or complete textbooks. We may need to verify your identity before acting. Changes to this policy will be dated on this page.")
]

def page(lang, owner, email, effective):
    zh = lang == "zh-CN"
    title = "MedCore 隐私政策" if zh else "MedCore Privacy Policy"
    url = "/trust/privacy.html" if zh else "/en/trust/privacy.html"
    other = "/en/trust/privacy.html" if zh else "/trust/privacy.html"
    alternate = "English" if zh else "简体中文"
    sections = "".join(
        f'<section><h2>{i}. {escape(heading)}</h2><p>' +
        escape(body).replace('{owner}', escape(owner)).replace('{email}', f'<a href="mailto:{escape(email)}">{escape(email)}</a>') +
        '</p></section>\n' for i, (heading, body) in enumerate(ZH if zh else EN, 1)
    )
    return f'''<!doctype html>
<html lang="{lang}">
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<link rel="canonical" href="https://getmedcore.com{url}">
<link rel="alternate" hreflang="{'en' if zh else 'zh-CN'}" href="https://getmedcore.com{other}">
<style>
:root{{color-scheme:light dark;font-family:system-ui,sans-serif;background:#f7f9fc;color:#172334;line-height:1.7}}
body{{margin:0}} header{{border-bottom:1px solid #98a8bd55}} nav,main,footer{{max-width:46rem;margin:auto;padding:1.25rem clamp(1rem,5vw,2rem)}}
nav{{display:flex;justify-content:space-between;gap:1rem}} a{{color:#174da6;text-underline-offset:.16em;overflow-wrap:anywhere}}
h1{{font-size:clamp(1.9rem,7vw,2.75rem);line-height:1.18;margin:.5em 0 .3em}}
h2{{font-size:1.18rem;margin:1.6em 0 .3em}} p{{margin:0 0 .75em}}
footer{{border-top:1px solid #98a8bd55}}
@media(prefers-color-scheme:dark){{:root{{background:#111927;color:#f0f4fb}}a{{color:#add1ff}}}}
</style></head><body>
<header><nav aria-label="{'导航' if zh else 'Navigation'}"><a href="/">MedCore</a><a href="{other}" lang="{'en' if zh else 'zh-CN'}">{alternate}</a></nav></header>
<main><h1>{title}</h1><p>{'生效及更新日期：' if zh else 'Effective and last updated: '}<time datetime="{effective}">{effective}</time></p>
{sections}</main>
<footer><a href="/">{'返回 MedCore 官网' if zh else 'Back to MedCore'}</a></footer></body></html>'''

if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--publisher", required=True)
    p.add_argument("--email", required=True)
    p.add_argument("--date", required=True, type=date.fromisoformat)
    p.add_argument("output", type=Path)
    a = p.parse_args()
    if not a.publisher.strip() or not re.fullmatch(r"[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}", a.email):
        p.error("A verified publisher and contact address are required.")
    for lang, target in [("zh-CN", "trust/privacy.html"), ("en", "en/trust/privacy.html")]:
        file = a.output / target
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(page(lang, a.publisher, a.email, a.date), encoding="utf-8")
