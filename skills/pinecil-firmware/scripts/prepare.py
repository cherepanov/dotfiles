#!/usr/bin/env python3
"""Download latest stable IronOS firmware and the matching Linux flasher."""

from __future__ import annotations

import argparse
import json
import platform
import shutil
import stat
import subprocess
import sys
import zipfile
from pathlib import Path

IRONOS_REPO = "Ralim/IronOS"
BLISP_REPO = "pine64/blisp"
WORKDIR = Path.home() / "pinecil-firmware"


def run(cmd: list[str], timeout: int = 120) -> None:
    proc = subprocess.run(cmd, text=True, capture_output=True, timeout=timeout)
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or proc.stdout.strip() or "command failed")


def latest_stable_tag() -> str:
    proc = subprocess.run(
        ["gh", "api", f"repos/{IRONOS_REPO}/releases/latest", "--jq", ".tag_name"],
        text=True,
        capture_output=True,
        timeout=30,
    )
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or "failed to query IronOS latest release")
    tag = proc.stdout.strip()
    if not tag:
        raise RuntimeError("empty latest IronOS tag")
    return tag


def blisp_asset() -> str:
    machine = platform.machine().lower()
    mapping = {
        "x86_64": "blisp-linux-x86_64.zip",
        "amd64": "blisp-linux-x86_64.zip",
        "aarch64": "blisp-linux-aarch64.zip",
        "arm64": "blisp-linux-aarch64.zip",
        "armv7l": "blisp-linux-armv7.zip",
        "riscv64": "blisp-linux-riscv64.zip",
    }
    if machine not in mapping:
        raise RuntimeError(f"no prebuilt blisp for arch {machine}")
    return mapping[machine]


def extract(zip_path: Path, dest: Path) -> None:
    dest.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(zip_path) as zf:
        zf.extractall(dest)


def find_one(root: Path, pattern: str) -> Path:
    matches = sorted(root.rglob(pattern))
    if not matches:
        raise RuntimeError(f"no {pattern} under {root}")
    return matches[0]


def prepare(model: str, lang: str, tag: str | None) -> dict:
    lang = lang.upper()
    tag = tag or latest_stable_tag()
    WORKDIR.mkdir(parents=True, exist_ok=True)
    firmware_dir = WORKDIR / tag / model
    firmware_dir.mkdir(parents=True, exist_ok=True)

    if model == "v2":
        asset = "Pinecilv2.zip"
        image_name = f"Pinecilv2_{lang}.bin"
    elif model == "v1":
        asset = "Pinecil.zip"
        image_name = f"Pinecil_{lang}.dfu"
    else:
        raise RuntimeError("model must be v1 or v2")

    zip_path = firmware_dir / asset
    run(
        [
            "gh",
            "release",
            "download",
            tag,
            "-R",
            IRONOS_REPO,
            "-p",
            asset,
            "-D",
            str(firmware_dir),
            "--clobber",
        ]
    )
    extract(zip_path, firmware_dir / "fw")
    image = find_one(firmware_dir / "fw", image_name)

    result = {
        "tag": tag,
        "model": model,
        "lang": lang,
        "image": str(image),
        "workdir": str(WORKDIR),
    }

    if model == "v2":
        tools = WORKDIR / "blisp"
        tools.mkdir(parents=True, exist_ok=True)
        blisp_zip = tools / blisp_asset()
        run(
            [
                "gh",
                "release",
                "download",
                "-R",
                BLISP_REPO,
                "-p",
                blisp_asset(),
                "-D",
                str(tools),
                "--clobber",
            ]
        )
        extract(blisp_zip, tools / "bin")
        blisp = find_one(tools / "bin", "blisp")
        blisp.chmod(blisp.stat().st_mode | stat.S_IEXEC)
        result["blisp"] = str(blisp)
        result["flash"] = f"sudo {blisp} write -c bl70x --reset {image}"
    else:
        dfu = shutil.which("dfu-util")
        result["dfu_util"] = dfu
        result["flash"] = f"dfu-util -D {image} -a 0"
        if dfu is None:
            result["missing"] = "dfu-util; install with: sudo apt-get install -y dfu-util"

    print(json.dumps(result, indent=2))
    return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", choices=("v1", "v2"), required=True)
    parser.add_argument("--lang", default="EN")
    parser.add_argument("--tag", help="IronOS tag; default is latest stable")
    args = parser.parse_args()
    prepare(args.model, args.lang, args.tag)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(1)
