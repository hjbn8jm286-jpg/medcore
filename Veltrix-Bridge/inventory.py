"""Read host and hypervisor observations. Never start, stop or reconfigure a guest."""

import json
import os
import plistlib
import re
import shutil
import subprocess
from datetime import datetime, timezone
from pathlib import Path

UTM = "/Applications/UTM.app/Contents/MacOS/utmctl"
PARALLELS = "/Applications/Parallels Desktop.app/Contents/MacOS/prlctl"
HOME = Path.home()


def command(*args):
    result = subprocess.run(args, capture_output=True, text=True, timeout=10)
    if result.returncode:
        raise RuntimeError(
            result.stderr.strip() or f"{args[0]} exited {result.returncode}"
        )
    return result.stdout.strip()


def readplist(path):
    return plistlib.loads(path.read_bytes())


def canonical_mac(mac):
    parts = mac.split(":") if ":" in mac else re.findall("..", mac)
    return ":".join(part.zfill(2).lower() for part in parts)


def snapshot():
    result = {
        "observed_utc": datetime.now(timezone.utc).isoformat(),
        "guests": [],
        "warnings": [],
    }
    host = result["host"] = {
        "macos": command("/usr/bin/sw_vers", "-productVersion"),
        "build": command("/usr/bin/sw_vers", "-buildVersion"),
        "cpu": command("/usr/sbin/sysctl", "-n", "machdep.cpu.brand_string"),
        "logical_cpu": int(command("/usr/sbin/sysctl", "-n", "hw.logicalcpu")),
        "physical_memory_bytes": int(command("/usr/sbin/sysctl", "-n", "hw.memsize")),
        "system_disk_free_bytes": shutil.disk_usage("/System/Volumes/Data").free,
        "pressure_level": int(
            command("/usr/sbin/sysctl", "-n", "kern.memorystatus_vm_pressure_level")
        ),
    }
    host["architecture"] = os.uname().machine
    arp = command("/usr/sbin/arp", "-an")
    addresses = {
        canonical_mac(mac): [addr, bridge]
        for addr, mac, bridge in re.findall(
            r"\(([\d.]+)\) at ([\da-fA-F:]+) on (bridge\d+)", arp
        )
    }

    def net(mac):
        item = addresses.get(canonical_mac(mac))
        return {
            "mac": mac,
            "neighbor_ip": item[0] if item else None,
            "neighbor_bridge": item[1] if item else None,
        }

    try:
        registered = {}
        for line in command(UTM, "list").splitlines()[1:]:
            uid, state, name = line.split(None, 2)
            registered[uid.lower()] = state
        for path in sorted(
            (HOME / "Library/Containers/com.utmapp.UTM/Data/Documents").glob(
                "*.utm/config.plist"
            )
        ):
            cfg = readplist(path)
            info = cfg["Information"]
            if info["UUID"].lower() not in registered:
                continue
            system = cfg["System"]
            result["guests"].append(
                {
                    "manager": "UTM",
                    "name": info["Name"],
                    "state": registered[info["UUID"].lower()],
                    "architecture": system.get("Architecture"),
                    "configured_cpus": system.get("CPUCount") or "automatic",
                    "configured_memory_mib": system.get("MemorySize"),
                    "network": [
                        dict(
                            mode=n.get("Mode"),
                            forward_count=len(n.get("PortForward", [])),
                            **net(n["MacAddress"]),
                        )
                        for n in cfg.get("Network", [])
                    ],
                }
            )
    except (
        OSError,
        ValueError,
        KeyError,
        RuntimeError,
        subprocess.TimeoutExpired,
    ) as err:
        result["warnings"].append("UTM: " + str(err))
    try:
        vm = json.loads(command(PARALLELS, "list", "-i", "-j", "Windows 11"))[0]
        hardware = vm["Hardware"]
        adapter = hardware["net0"]
        result["guests"].append(
            dict(
                manager="Parallels",
                name=vm["Name"],
                state=vm["State"],
                os=vm["OS"],
                configured_cpus=hardware["cpu"]["cpus"],
                configured_memory=hardware["memory"]["size"],
                sharing=vm.get("Host defined sharing"),
                network=[dict(mode=adapter["type"], **net(adapter["mac"]))],
            )
        )
    except (
        OSError,
        ValueError,
        KeyError,
        RuntimeError,
        IndexError,
        subprocess.TimeoutExpired,
    ) as err:
        result["warnings"].append("Parallels: " + str(err))
    try:
        library = Path(
            command(
                "/usr/bin/defaults", "read", "codes.rambo.VirtualBuddy", "libraryPath"
            )
        )
        for bundle in library.glob("*.vbvm"):
            cfg = readplist(bundle / ".vbdata/Config.plist")
            hw = cfg["hardware"]
            held = subprocess.run(
                ["/usr/sbin/lsof", "-t", str(bundle / "Disk.img")],
                capture_output=True,
                timeout=8,
            )
            state = (
                "disk in use"
                if held.returncode == 0
                else (
                    "saved session on disk"
                    if (bundle / "SavedSession").exists()
                    else "no open disk observed"
                )
            )
            result["guests"].append(
                dict(
                    manager="VirtualBuddy",
                    name=bundle.stem,
                    state=state,
                    configured_cpus=hw.get("cpuCount"),
                    configured_ram_bytes=hw.get("memorySize"),
                    shared_folder_count=len(cfg.get("sharedFolders", [])),
                    network=[
                        dict(kind=n.get("kind"), **net(n["macAddress"]))
                        for n in hw.get("networkDevices", [])
                    ],
                )
            )
    except (
        OSError,
        ValueError,
        KeyError,
        RuntimeError,
        subprocess.TimeoutExpired,
    ) as err:
        result["warnings"].append("VirtualBuddy: " + str(err))
    return result
