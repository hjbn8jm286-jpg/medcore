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

    def handle_starttag(self, tag, attrs):
        href = dict(attrs).get("href", "")
        if tag == "a" and href.startswith("/downloads/"):
            self.links.add(href)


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

    links = []
    for lang in ("zh", "en"):
        with fetch("/" + lang + "/download") as resp:
            reader = DownloadLinks()
            reader.feed(resp.read().decode())
            links.append(reader.links)
    if not links[0] or links[0] != links[1]:
        raise ValueError("No downloads or inconsistent language pages")
    catalog = json.loads((ROOT / "Server/deploy/website/releases.json").read_text())
    known = {
        f"/downloads/MedCore-{r['version']}-{r['build']}-{r['architectures']}.{r['format']}": r
        for r in catalog
    }
    for link in sorted(links[0]):
        release = known[link]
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
            if args.mac_signature:
                verify_mac(archive, release, directory)
            print(link, archive.stat().st_size, digest.hexdigest())


if __name__ == "__main__":
    main()
