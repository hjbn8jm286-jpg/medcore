#!/usr/bin/env python3
"""Read-only preflight for two successive MedCore Store MSIX releases."""
import argparse
import re
import xml.etree.ElementTree as ET
from pathlib import Path
from zipfile import ZipFile

NS = {"f": "http://schemas.microsoft.com/appx/manifest/foundation/windows10"}

def require(ok, detail):
    if not ok:
        raise ValueError(detail)

def inspect(path, expected_arch, identity):
    with ZipFile(path) as z:
        names = z.namelist()
        require(len({s.lower() for s in names}) == len(names), f"{path}: duplicate archive entries")
        require("AppxBlockMap.xml" in names, f"{path}: missing block map")
        bad = [s for s in names if s.lower().endswith((".pfx", ".p12", ".epub", ".pdf", ".sqlite-wal", ".sqlite-shm"))]
        require(not bad, f"{path}: unexpected private/source assets: {bad}")
        r = ET.fromstring(z.read("AppxManifest.xml"))
        i = r.find("f:Identity", NS).attrib
        display = r.findtext("f:Properties/f:PublisherDisplayName", namespaces=NS)
        require((i["Name"], i["Publisher"], display) == identity, f"{path}: Partner Center identity mismatch")
        require("releaseqa" not in i["Name"].lower() and "release qa" not in i["Publisher"].lower(), f"{path}: QA identity")
        require(i["ProcessorArchitecture"] == expected_arch, f"{path}: architecture mismatch")
        version = i["Version"]
        require(re.fullmatch(r"[0-9]+(?:\.[0-9]+){3}", version), f"{path}: invalid version")
        v = tuple(map(int, version.split(".")))
        require(0 < v[0] <= 65535 and all(0 <= section <= 65535 for section in v[1:]) and v[3] == 0,
                f"{path}: Store input version must have revision 0")
        applications = r.findall("f:Applications/f:Application", NS)
        require(len(applications) == 1 and applications[0].get("Id") == "MedCore" and
                applications[0].get("Executable") == "MedCore.exe" and "MedCore.exe" in names,
                f"{path}: MedCore application launch identity or executable mismatch")
        return v

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--name", required=True); p.add_argument("--publisher", required=True)
    p.add_argument("--publisher-display", required=True)
    for generation in ("old", "new"):
        for arch in ("x64", "arm64"):
            p.add_argument(f"--{generation}-{arch}", type=Path, required=True)
    a = p.parse_args()
    identity = (a.name, a.publisher, a.publisher_display)
    try:
        vs = {generation: [inspect(getattr(a, f"{generation}_{arch}"), arch, identity)
                           for arch in ("x64", "arm64")] for generation in ("old", "new")}
        require(all(pair[0] == pair[1] for pair in vs.values()), "Architecture versions diverge")
        require(vs["new"][0] > vs["old"][0], "Upgrade must strictly increment the Store version")
    except (ValueError, KeyError, AttributeError, OSError, ET.ParseError) as e:
        p.exit(1, f"FAIL: {e}\n")
    print("PASS: consistent Store identity and versions; increasing version for both architectures; entry point present.")
    print("Not verified: Microsoft signatures, Store delivery, two-device runtime, data migration, or feature parity.")

if __name__ == "__main__":
    main()
