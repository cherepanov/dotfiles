#!/usr/bin/env python3
"""Report Miniware ES15/ES15S presence, USB mode, and latest official firmware."""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

USB_ID = "0483:5720"
DOWNLOAD = "https://forum.minidso.com/forumdownload"
WORKDIR = Path.home() / "es15-firmware"
UA = {"User-Agent": "Mozilla/5.0"}
MODELS = {
    "es15": {
        "labels": ("ES15_APP", "ES15_DFU"),
        "zip_prefix": "ES15APPV",
        "thread": "https://forum.minidso.com/forum.php?mod=viewthread&tid=4611",
    },
    "es15s": {
        "labels": ("ES15S_APP", "ES15S_DFU"),
        "zip_prefix": "ES15SAPPV",
        "thread": "https://forum.minidso.com/forum.php?mod=viewthread&tid=5649",
    },
}


def run(cmd: list[str], timeout: int = 20) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, text=True, capture_output=True, timeout=timeout)


def http_head(url: str) -> int:
    req = urllib.request.Request(url, method="HEAD", headers=UA)
    last = 0
    for _ in range(3):
        try:
            with urllib.request.urlopen(req, timeout=20) as resp:
                return int(resp.status)
        except urllib.error.HTTPError as exc:
            return int(exc.code)
        except urllib.error.URLError:
            last = 0
    return last


def zip_code(version: str) -> str:
    major, minor = version.split(".", 1)
    minor = re.sub(r"[^0-9].*$", "", minor)
    return f"{int(major)}{int(minor):02d}"


def version_from_code(code: str) -> str:
    if len(code) < 2:
        raise ValueError(code)
    return f"{int(code[:-2])}.{int(code[-2:])}"


def zip_url(model: str, version: str) -> str:
    return f"{DOWNLOAD}/{MODELS[model]['zip_prefix']}{zip_code(version)}.zip"


def zip_exists(model: str, code: int) -> bool:
    url = f"{DOWNLOAD}/{MODELS[model]['zip_prefix']}{code}.zip"
    status = http_head(url)
    if status == 200:
        return True
    if status == 404:
        return False
    raise RuntimeError(f"firmware probe failed ({status}): {url}")


def latest_releases(models: tuple[str, ...] | list[str] | None = None) -> dict:
    names = list(models or MODELS)
    if len(names) == 1:
        return {names[0]: latest_for(names[0])}
    with ThreadPoolExecutor(max_workers=len(names)) as pool:
        return dict(zip(names, pool.map(latest_for, names)))


def latest_for(model: str) -> dict:
    last = None
    code = 100
    with ThreadPoolExecutor(max_workers=16) as pool:
        while code <= 299:
            batch = list(range(code, min(code + 20, 300)))
            hits = [c for c, ok in zip(batch, pool.map(lambda n: zip_exists(model, n), batch)) if ok]
            if hits:
                last = max(hits)
                code += 20
                continue
            if last is None:
                code += 20
                continue
            break
    if last is None:
        raise RuntimeError(f"no official {model} firmware zip found")
    version = version_from_code(str(last))
    return {
        "model": model,
        "latest": version,
        "zip": zip_url(model, version),
        "thread": MODELS[model]["thread"],
    }


def parse_sver(value: str | None) -> str | None:
    if not value:
        return None
    m = re.search(r"(\d+\.\d+)", value)
    return m.group(1) if m else None


def parse_version(tag: str | None) -> tuple[int, int] | None:
    ver = parse_sver(tag)
    if not ver:
        return None
    major, minor = ver.split(".", 1)
    return int(major), int(minor)


def compare(installed: str | None, latest: str | None) -> str:
    a, b = parse_version(installed), parse_version(latest)
    if a is None or b is None:
        return "unknown"
    if a < b:
        return "behind"
    if a > b:
        return "ahead"
    return "current"


def lsblk_disks() -> list[dict]:
    proc = run(["lsblk", "-J", "-o", "NAME,LABEL,MODEL,VENDOR,TRAN,FSTYPE,MOUNTPOINT,SIZE,TYPE"])
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or "lsblk failed")
    data = json.loads(proc.stdout)
    disks = []
    for dev in data.get("blockdevices", []):
        if dev.get("type") != "disk":
            continue
        disks.append(dev)
    return disks


def classify_label(label: str | None) -> tuple[str | None, str | None]:
    if not label:
        return None, None
    key = label.strip().upper()
    for model, meta in MODELS.items():
        if key in meta["labels"]:
            mode = "dfu" if key.endswith("_DFU") else "app"
            return model, mode
    return None, None


def usb_present() -> bool:
    return USB_ID in run(["lsusb"]).stdout.lower()


def read_config(mountpoint: str | None) -> dict | None:
    if not mountpoint:
        return None
    path = Path(mountpoint) / "CONFIG.TXT"
    if not path.is_file():
        alt = Path(mountpoint) / "config.txt"
        path = alt if alt.is_file() else path
    if not path.is_file():
        return None
    text = path.read_text(errors="replace")
    mode_line = next((ln for ln in text.splitlines() if ln.startswith("Mode=")), "")
    return {
        "path": str(path),
        "safe_mode_supported": "3-Safe" in text,
        "mode_line": mode_line.strip(),
    }


def detect() -> dict:
    hits = []
    for disk in lsblk_disks():
        model, mode = classify_label(disk.get("label"))
        if not model:
            continue
        hits.append(
            {
                "device": f"/dev/{disk['name']}",
                "label": disk.get("label"),
                "model_name": (disk.get("model") or "").strip(),
                "vendor": (disk.get("vendor") or "").strip(),
                "mountpoint": disk.get("mountpoint"),
                "model": model,
                "mode": mode,
            }
        )
    usb = usb_present()
    if not hits:
        return {
            "usb_present": usb,
            "model": None,
            "mode": None,
            "device": None,
            "miss": "no ES15/ES15S FAT label" if usb else "no 0483:5720 USB device",
        }
    hit = hits[0]
    return {
        "usb_present": usb,
        "model": hit["model"],
        "mode": hit["mode"],
        "device": hit["device"],
        "disks": hits,
        "config": read_config(hit.get("mountpoint")) if hit["mode"] == "app" else None,
        "miss": None,
    }


def self_check() -> int:
    assert zip_code("1.10") == "110"
    assert zip_code("1.09") == "109"
    assert zip_code("1.71S") == "171"
    assert version_from_code("110") == "1.10"
    assert classify_label("ES15_APP") == ("es15", "app")
    assert classify_label("ES15_DFU") == ("es15", "dfu")
    assert classify_label("ES15S_APP") == ("es15s", "app")
    assert compare("1.09", "1.10") == "behind"
    assert compare("1.71S", "1.71") == "current"
    latest = latest_releases()
    assert latest["es15"]["latest"]
    assert latest["es15s"]["latest"]
    print("SELF-CHECK: ok")
    print(json.dumps(latest, indent=2))
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-check", action="store_true")
    parser.add_argument("--latest-only", action="store_true")
    parser.add_argument("--sver", help="APP version read from the OLED, e.g. 1.09 or 1.71S")
    args = parser.parse_args()

    if args.self_check:
        return self_check()

    detected = None if args.latest_only else detect()
    if args.latest_only or not detected or not detected.get("model"):
        releases = latest_releases()
    else:
        releases = latest_releases([detected["model"]])
    payload: dict = {"workdir": str(WORKDIR), "releases": releases}
    if args.latest_only:
        print(json.dumps(payload, indent=2))
        return 0

    payload.update(detected)
    model = payload.get("model")
    latest = releases[model]["latest"] if model else None
    payload["latest"] = latest
    payload["installed"] = parse_sver(args.sver)
    payload["vs_latest"] = compare(args.sver, latest)
    print(json.dumps(payload, indent=2))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(1)
