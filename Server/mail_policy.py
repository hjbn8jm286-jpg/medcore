"""发信域名的 SPF / DKIM / DMARC 配置检查。

只做**只读**的 DNS 查询，不发信、不改 DNS。用于两处：
- 部署前自检（运维命令）；
- 启用正式发送前的守卫：SPF/DKIM 缺失时拒绝把服务标记为「已验证」。

DNS 解析器通过参数注入，测试不需要真实网络。
"""

from __future__ import annotations

import os
from dataclasses import dataclass


@dataclass(frozen=True)
class PolicyIssue:
    level: str      # error / warn
    code: str
    message: str


def dns_resolver():
    """生产用解析器：dnspython 可用时返回真实查询函数，否则返回 None。

    依赖刻意保持惰性：没有 dnspython 时服务仍可启动，只是无法做策略自检。
    """
    try:
        import dns.resolver
    except ImportError:
        return None

    def resolve(name: str, rtype: str):
        try:
            return [record.to_text().strip('"') for record in dns.resolver.resolve(name, rtype)]
        except Exception:
            return []

    return resolve


class MailPolicy:
    def __init__(self, resolver, dkim_selectors=None):
        self._resolve = resolver
        self._selectors = tuple(dkim_selectors or _default_selectors())

    def check(self, domain: str, expected_providers: tuple[str, ...] = ()) -> list[PolicyIssue]:
        issues: list[PolicyIssue] = []
        if self._resolve is None:
            return [PolicyIssue("warn", "resolver-unavailable", "未安装 DNS 解析依赖，跳过 SPF/DKIM/DMARC 检查")]

        # --- SPF ---
        txt = [value for value in self._resolve(domain, "TXT") if value.startswith("v=spf1")]
        if not txt:
            issues.append(PolicyIssue("error", "spf-missing", f"{domain} 没有 SPF 记录，国内与海外邮箱都可能判为垃圾邮件"))
        elif len(txt) > 1:
            issues.append(PolicyIssue("error", "spf-multiple", f"{domain} 有多条 SPF 记录，接收方会按 permerror 处理"))
        else:
            record = txt[0].lower()
            if "+all" in record:
                issues.append(PolicyIssue("error", "spf-permissive", "SPF 以 +all 结尾，等于允许任何主机代发"))
            elif "-all" not in record and "~all" not in record:
                issues.append(PolicyIssue("warn", "spf-no-all", "SPF 未以 -all 或 ~all 结尾，策略不明确"))
            for provider in expected_providers:
                if provider.lower() not in record:
                    issues.append(PolicyIssue("error", "spf-provider-missing",
                                              f"SPF 记录里没有 {provider}，该通道发出的邮件可能被拒"))

        # --- DKIM ---
        found_selectors = [selector for selector in self._selectors
                           if self._resolve(f"{selector}._domainkey.{domain}", "TXT")]
        if not found_selectors:
            issues.append(PolicyIssue("error", "dkim-missing",
                                      "未找到任何 DKIM 选择器记录；发信前必须在服务商后台生成并写入 DNS"))

        # --- DMARC ---
        dmarc = [value for value in self._resolve(f"_dmarc.{domain}", "TXT") if value.startswith("v=DMARC1")]
        if not dmarc:
            issues.append(PolicyIssue("warn", "dmarc-missing", "没有 DMARC 记录，退信与伪造处置缺少策略"))
        elif "p=none" in dmarc[0].lower():
            issues.append(PolicyIssue("warn", "dmarc-none", "DMARC 为 p=none，仅观察不拦截；稳定后可改 quarantine"))
        return issues

    @staticmethod
    def blocking(issues) -> bool:
        return any(issue.level == "error" for issue in issues)


def _default_selectors() -> tuple[str, ...]:
    """DKIM 选择器：可用 DKIM_SELECTORS 覆盖；默认覆盖 Resend 与阿里云各区域的命名。"""
    raw = os.getenv("DKIM_SELECTORS", "")
    if raw.strip():
        return tuple(item.strip() for item in raw.split(",") if item.strip())
    return ("resend", "aliyun", "aliyun-cn-hangzhou", "aliyun-cn-shanghai",
            "aliyun-cn-beijing", "aliyun-ap-southeast-1", "default", "s1", "s2")
