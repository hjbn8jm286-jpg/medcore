#!/usr/bin/env python3
"""Render the public download page and exact Caddy paths from verified releases."""
import argparse
import hashlib
import json
import os
import re
import tempfile
from datetime import date
from html import escape
from pathlib import Path
from string import Template

DEPLOY = Path(__file__).resolve().parents[1] / "Server/deploy"
ARCHITECTURES = {"universal": "支持 Apple 芯片和 Intel 处理器", "arm64": "适用于 Apple 芯片"}


def verify(release, downloads):
    version, build = release["version"], release["build"]
    if not re.fullmatch(r"[0-9]+(?:\.[0-9]+){1,3}", version) or type(build) is not int or build < 1:
        raise ValueError("无效的版本号或构建号")
    arch, fmt = release["architectures"], release["format"]
    if arch not in ARCHITECTURES or fmt not in {"zip", "tar.xz"}:
        raise ValueError("不支持的架构或安装包格式")
    date.fromisoformat(release["published"])
    name = f"MedCore-{version}-{build}-{arch}.{fmt}"
    package = downloads / name
    if not package.is_file() or package.is_symlink():
        raise ValueError(f"缺少正式安装包或文件为符号链接：{name}")
    digest = hashlib.sha256()
    with package.open("rb") as file:
        for block in iter(lambda: file.read(1024 * 1024), b""):
            digest.update(block)
    if digest.hexdigest() != release["sha256"]:
        raise ValueError(f"安装包 SHA-256 不匹配：{name}")
    return "/downloads/" + name


def render(deploy):
    source, public = deploy / "website", deploy / "public-mac"
    releases = json.loads((source / "releases.json").read_text())
    releases = [r for r in releases if r.get("public", True)]
    if not releases:
        raise ValueError("正式发布清单为空")
    releases.sort(key=lambda r: r["build"], reverse=True)
    if len({r["build"] for r in releases}) != len(releases):
        raise ValueError("正式发布清单存在重复构建号")
    urls = [verify(r, public / "downloads") for r in releases]
    history = []
    for r, url in zip(releases, urls):
        published = escape(r["published"])
        history.append(
            f'    <article><h3>Mac {escape(r["version"])} · 构建 {r["build"]}</h3>\n'
            f'      <time datetime="{published}">{published}</time>\n'
            f'      <p>{escape(r["notes"])}</p>'
            + (f'\n      <p><a href="{url}" download>下载此版本</a></p>' if url != urls[0] else "")
            + '</article>'
        )
    latest = releases[0]
    page = Template((source / "index.template.html").read_text()).substitute(
        version=latest["version"], build=latest["build"], url=urls[0],
        minimum_macos=escape(latest["minimum_macos"]), sha256=latest["sha256"],
        architectures=ARCHITECTURES[latest["architectures"]], history="\n".join(history),
    )
    return {public / "index.html": page, public / "downloads.caddy": "path " + " ".join(urls) + "\n"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Verify packages and detect stale output")
    parser.add_argument("--deploy-dir", type=Path, default=DEPLOY, help="Local staging directory")
    args = parser.parse_args()
    outputs = render(args.deploy_dir)
    stale = [p for p, content in outputs.items() if not p.exists() or p.read_bytes() != content.encode()]
    if args.check and stale:
        parser.exit(1, "需要更新：" + ", ".join(p.name for p in stale) + "\n")
    for path in stale:
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
            f.write(outputs[path].encode())
            os.fchmod(f.fileno(), 0o644)
        os.replace(f.name, path)
    print("已核对官网发布清单、安装包和页面。")


if __name__ == "__main__":
    main()
