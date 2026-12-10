"""Verify anonymous download from both language pages against the trusted release manifest."""

import argparse
import hashlib
import json
import plistlib
import subprocess
import tempfile
from html.parser import HTMLParser
from pathlib import Path
from urllib import request
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[2]


class DownloadLinks(HTMLParser):
    def __init__(self):
        super().__init__()
        self.links = set()
        self.primary = []

    def handle_starttag(self, tag, attrs):
        href = dict(attrs).get("href", "")
        if tag == "a" and href.startswith("/downloads/"):
            self.links.add(href)
            if "primary" in dict(attrs).get("class", "").split():
                self.primary.append(href)


def verify_mac(archive, release, directory):
    unpack = directory / "unpacked"
    unpack.mkdir()
    command = (
        ["ditto", "-x", "-k", str(archive), str(unpack)]
        if release["format"] == "zip"
        else ["tar", "-xf", str(archive), "-C", str(unpack)]
    )
    subprocess.run(command, check=True)
    app = unpack / "MedCore.app"
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    expected = (
        release["version"],
        str(release["build"]),
        release["minimum_macos"],
        "app.medcore.mac",
    )
    if (
        tuple(
            info[k]
            for k in (
                "CFBundleShortVersionString",
                "CFBundleVersion",
                "LSMinimumSystemVersion",
                "CFBundleIdentifier",
            )
        )
        != expected
    ):
        raise ValueError("Metadata differs from release manifest")
    subprocess.run(
        [
            "codesign",
            "--verify",
            "--deep",
            "--strict",
            "--all-architectures",
            '-R=anchor apple generic and certificate leaf[subject.OU] = "3P3Y8A46T6"',
            str(app),
        ],
        check=True,
    )
    subprocess.run(["xcrun", "stapler", "validate", str(app)], check=True)
    subprocess.run(["spctl", "--assess", "--type", "execute", str(app)], check=True)
    archs = set(
        subprocess.check_output(
            [
                "lipo",
                "-archs",
                str(app / "Contents/MacOS" / info["CFBundleExecutable"]),
            ],
            text=True,
        ).split()
    )
    expected_archs = (
        {"arm64", "x86_64"} if release["architectures"] == "universal" else {"arm64"}
    )
    if archs != expected_archs:
        raise ValueError(f"Unexpected architectures: {archs}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("origin")
    parser.add_argument(
        "--mac-signature",
        action="store_true",
        help="Check the exact trusted archive on macOS",
    )
    parser.add_argument("--direct", action="store_true", help="Bypass system proxy")
    parser.add_argument("--manifest", type=Path, default=ROOT / "Portal/ops/stage-releases.json")
    args = parser.parse_args()
    origin = args.origin.rstrip("/")
    u = urlsplit(origin)
    if (
        u.path
        or u.username
        or u.password
        or u.query
        or u.fragment
        or not (
            u.scheme == "https"
            or (u.scheme == "http" and u.hostname in ("127.0.0.1", "localhost"))
        )
    ):
        parser.error("Supply an HTTPS site origin or a loopback HTTP origin.")
    http = (
        request.build_opener(request.ProxyHandler({}))
        if args.direct
        else request.build_opener()
    )

    def fetch(path):
        resp = http.open(origin + path, timeout=30)
        if resp.status != 200 or resp.geturl() != origin + path:
            resp.close()
            raise ValueError("Download or page redirected or unavailable: " + path)
        return resp

    catalog = json.loads(args.manifest.read_text())
    known = {}
    for row in sorted(catalog, key=lambda r: r["build"], reverse=True):
        if row.get("public", True):
            archive_name = f"MedCore-{row['version']}-{row['build']}-{row['architectures']}.{row['format']}"
            public_path = urlsplit(row["url"]).path if "url" in row else "/downloads/" + archive_name
            known[public_path] = row
    if not known:
        raise ValueError("The catalog contains no public Mac releases")
    expected_latest = next(iter(known))
    mac_downloads = set(known)
    platform_path = args.manifest.with_name("platform-releases.json")
    if platform_path.exists():
        for platform in json.loads(platform_path.read_text()).values():
            for package in platform["packages"]:
                known["/downloads/" + package["name"]] = package
    def links_on(path):
        with fetch(path) as response:
            reader = DownloadLinks()
            reader.feed(response.read().decode())
            return reader

    for lang in ("zh", "en"):
        home = links_on(f"/{lang}/")
        downloads = links_on(f"/{lang}/download")
        changes = links_on(f"/{lang}/changelog")
        if home.primary != [expected_latest] or downloads.primary != [expected_latest]:
            raise ValueError(f"{lang}: home and download page must feature the latest public release")
        if downloads.links != set(known) or changes.links != mac_downloads:
            raise ValueError(f"{lang}: download links or history differ from the release catalog")
    for link, release in known.items():
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            archive = directory / "release"
            digest = hashlib.sha256()
            with fetch(link) as response, archive.open("wb") as f:
                for block in iter(lambda: response.read(512 * 1024), b""):
                    digest.update(block)
                    f.write(block)
            if digest.hexdigest() != release["sha256"]:
                raise ValueError("Downloaded hash differs from manifest")
            if "bytes" in release and archive.stat().st_size != release["bytes"]:
                raise ValueError("Downloaded length differs from manifest")
            if args.mac_signature and "minimum_macos" in release:
                verify_mac(archive, release, directory)
            print(link, archive.stat().st_size, digest.hexdigest())


if __name__ == "__main__":
    main()
