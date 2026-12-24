#!/usr/bin/env python3
"""Report Pinecil presence, installed IronOS, and latest GitHub releases."""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import time
from pathlib import Path

IRONOS_REPO = "Ralim/IronOS"
BLE_BUILD_UUID = "9eae1003-9d0d-48c5-aa55-33e27f9bc533"
V1_DFU_ID = "28e9:0189"
WORKDIR = Path.home() / "pinecil-firmware"


def run(cmd: list[str], timeout: int = 20) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, text=True, capture_output=True, timeout=timeout)


def gh_json(args: list[str]):
    proc = run(["gh", "api", *args], timeout=30)
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or proc.stdout.strip() or "gh api failed")
    return json.loads(proc.stdout)


def latest_releases() -> dict:
    latest = gh_json([f"repos/{IRONOS_REPO}/releases/latest"])
    releases = gh_json([f"repos/{IRONOS_REPO}/releases?per_page=10"])
    prerelease = next((r for r in releases if r.get("prerelease")), None)
    return {
        "latest_stable": latest.get("tag_name"),
        "latest_stable_url": latest.get("html_url"),
        "latest_stable_published": latest.get("published_at"),
        "latest_prerelease": None if prerelease is None else prerelease.get("tag_name"),
        "latest_prerelease_url": None if prerelease is None else prerelease.get("html_url"),
        "assets": {
            "v1": "Pinecil.zip",
            "v2": "Pinecilv2.zip",
        },
    }


def parse_version(tag: str | None) -> tuple[int, int, int] | None:
    if not tag:
        return None
    m = re.match(r"v?(\d+)\.(\d+)(?:\.(\d+))?", tag.strip(), re.I)
    if not m:
        return None
    return int(m.group(1)), int(m.group(2)), int(m.group(3) or 0)


def usb_state() -> dict:
    lsusb = run(["lsusb"]).stdout
    tty = sorted(str(p) for p in Path("/dev").glob("ttyACM*"))
    dfu = V1_DFU_ID in lsusb.lower() or "28e9:0189" in lsusb
    bouffalo = "349b:" in lsusb.lower()
    return {
        "v1_dfu": dfu,
        "v2_flash_usb": bouffalo,
        "tty_acm": tty,
        "lsusb_hits": [
            line.strip()
            for line in lsusb.splitlines()
            if "28e9:0189" in line.lower() or "349b:" in line.lower() or "bouffalo" in line.lower()
        ],
    }


def bluez_objects():
    import dbus

    bus = dbus.SystemBus()
    manager = dbus.Interface(
        bus.get_object("org.bluez", "/"),
        "org.freedesktop.DBus.ObjectManager",
    )
    return bus, manager.GetManagedObjects()


def find_pinecils(objects) -> list[dict]:
    found = []
    for path, ifaces in objects.items():
        device = ifaces.get("org.bluez.Device1")
        if not device:
            continue
        name = str(device.get("Name") or device.get("Alias") or "")
        uuids = [str(u).lower() for u in device.get("UUIDs") or []]
        if name.lower().startswith("pinecil") or "9eae1000-9d0d-48c5-aa55-33e27f9bc533" in uuids:
            found.append(
                {
                    "path": str(path),
                    "address": str(device.get("Address")),
                    "name": name,
                    "connected": bool(device.get("Connected")),
                }
            )
    return found


def scan_ble(seconds: int = 8) -> None:
    run(["bluetoothctl", "--timeout", str(seconds), "scan", "on"], timeout=seconds + 5)


def wait_services(bus, path: str, timeout: float = 12.0) -> bool:
    import dbus

    deadline = time.time() + timeout
    while time.time() < deadline:
        props = dbus.Interface(bus.get_object("org.bluez", path), "org.freedesktop.DBus.Properties")
        if bool(props.Get("org.bluez.Device1", "ServicesResolved")):
            return True
        time.sleep(0.3)
    return False


def read_build(bus, device_path: str) -> str | None:
    import dbus

    objects = dbus.Interface(
        bus.get_object("org.bluez", "/"),
        "org.freedesktop.DBus.ObjectManager",
    ).GetManagedObjects()
    for path, ifaces in objects.items():
        char = ifaces.get("org.bluez.GattCharacteristic1")
        if not char:
            continue
        if str(path).startswith(device_path) and str(char.get("UUID")).lower() == BLE_BUILD_UUID:
            gatt = dbus.Interface(
                bus.get_object("org.bluez", path),
                "org.bluez.GattCharacteristic1",
            )
            data = bytes(gatt.ReadValue({}))
            return data.decode("utf-8", "replace").strip("\x00").strip()
    return None


def read_installed() -> dict:
    result = {
        "ble_devices": [],
        "installed": None,
        "model_guess": None,
        "ble_error": None,
    }
    try:
        scan_ble()
        bus, objects = bluez_objects()
        devices = find_pinecils(objects)
        result["ble_devices"] = [
            {"address": d["address"], "name": d["name"], "connected": d["connected"]} for d in devices
        ]
        if not devices:
            result["ble_error"] = "no Pinecil advertising; BLE may be off, iron unpowered, or this is a V1"
            return result
        if len(devices) > 1:
            result["ble_error"] = "multiple Pinecils found; pass --address"
        target = devices[0]
        device = dbus_device(bus, target["path"])
        if not target["connected"]:
            device.Connect()
        if not wait_services(bus, target["path"]):
            result["ble_error"] = "connected but GATT services did not resolve"
            return result
        result["installed"] = read_build(bus, target["path"])
        result["model_guess"] = "Pinecil V2"
        try:
            device.Disconnect()
        except Exception:
            pass
        return result
    except Exception as exc:
        result["ble_error"] = str(exc)
        return result


def dbus_device(bus, path: str):
    import dbus

    return dbus.Interface(bus.get_object("org.bluez", path), "org.bluez.Device1")


def read_installed_address(address: str) -> dict:
    result = {"ble_devices": [], "installed": None, "model_guess": None, "ble_error": None}
    try:
        scan_ble()
        bus, objects = bluez_objects()
        devices = [d for d in find_pinecils(objects) if d["address"].lower() == address.lower()]
        if not devices:
            # still try BlueZ path from MAC
            path = "/org/bluez/hci0/dev_" + address.replace(":", "_")
            devices = [{"path": path, "address": address, "name": "", "connected": False}]
        target = devices[0]
        result["ble_devices"] = [{"address": target["address"], "name": target["name"]}]
        device = dbus_device(bus, target["path"])
        props_connected = False
        try:
            import dbus

            props = dbus.Interface(bus.get_object("org.bluez", target["path"]), "org.freedesktop.DBus.Properties")
            props_connected = bool(props.Get("org.bluez.Device1", "Connected"))
        except Exception:
            props_connected = False
        if not props_connected:
            device.Connect()
        if not wait_services(bus, target["path"]):
            result["ble_error"] = "connected but GATT services did not resolve"
            return result
        result["installed"] = read_build(bus, target["path"])
        result["model_guess"] = "Pinecil V2"
        try:
            device.Disconnect()
        except Exception:
            pass
        return result
    except Exception as exc:
        result["ble_error"] = str(exc)
        return result


def compare(installed: str | None, latest: str | None) -> str:
    a, b = parse_version(installed), parse_version(latest)
    if a is None or b is None:
        return "unknown"
    if a < b:
        return "behind"
    if a > b:
        return "ahead"
    return "current"


def self_check() -> int:
    releases = latest_releases()
    assert releases["latest_stable"], "missing latest stable tag"
    assert parse_version("v2.21") == (2, 21, 0)
    assert compare("v2.21", "v2.23") == "behind"
    assert compare("v2.23", "v2.23") == "current"
    print("SELF-CHECK: ok")
    print(json.dumps(releases, indent=2))
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-check", action="store_true")
    parser.add_argument("--latest-only", action="store_true")
    parser.add_argument("--address", help="BLE MAC of a specific Pinecil")
    args = parser.parse_args()

    if args.self_check:
        return self_check()

    payload = {
        "workdir": str(WORKDIR),
        "usb": usb_state(),
        "releases": latest_releases(),
    }
    if args.latest_only:
        print(json.dumps(payload, indent=2))
        return 0

    ble = read_installed_address(args.address) if args.address else read_installed()
    payload["ble"] = ble
    payload["installed"] = ble.get("installed")
    payload["model_guess"] = ble.get("model_guess")
    if payload["usb"]["v1_dfu"]:
        payload["model_guess"] = "Pinecil V1"
    elif payload["usb"]["v2_flash_usb"] and not payload["model_guess"]:
        payload["model_guess"] = "Pinecil V2"
    payload["vs_stable"] = compare(payload["installed"], payload["releases"]["latest_stable"])
    print(json.dumps(payload, indent=2))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(1)
