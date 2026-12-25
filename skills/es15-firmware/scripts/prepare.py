#!/usr/bin/env python3
"""Download and verify the latest official ES15 or ES15S HEX firmware."""

from __future__ import annotations

import argparse
import json
import sys
import urllib.request
import zipfile
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import status

WORKDIR = Path.home() / "es15-firmware"
UA = {"User-Agent": "Mozilla/5.0"}
IDENTITY = {
    "es15": b"This is ES15 APP",
    "es15s": b"This is ES15S APP",
}


def download(url: str, dest: Path) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    req = urllib.request.Request(url, headers=UA)
    with urllib.request.urlopen(req, timeout=60) as resp:
        dest.write_bytes(resp.read())


def extract_hex(zip_path: Path, dest: Path) -> Path:
    dest.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(zip_path) as zf:
        zf.extractall(dest)
    matches = sorted(dest.rglob("*.hex")) + sorted(dest.rglob("*.HEX"))
    if not matches:
        raise RuntimeError(f"no .hex in {zip_path}")
    return matches[0]


def ihex_blob(path: Path) -> bytes:
    mem: dict[int, int] = {}
    base = 0
    for line in path.read_text(errors="replace").splitlines():
        if not line.startswith(":"):
            continue
        count = int(line[1:3], 16)
        addr = int(line[3:7], 16)
        typ = int(line[7:9], 16)
        data = bytes.fromhex(line[9 : 9 + count * 2])
        if typ == 0:
            start = base + addr
            for i, byte in enumerate(data):
                mem[start + i] = byte
        elif typ == 4:
            base = int.from_bytes(data, "big") << 16
        elif typ == 2:
            base = int.from_bytes(data, "big") << 4
        elif typ == 1:
            break
    if not mem:
        raise RuntimeError(f"empty Intel HEX: {path}")
    return bytes(mem[k] for k in sorted(mem))


def verify_hex(path: Path, model: str, version: str | None = None) -> None:
    blob = ihex_blob(path)
    ident = IDENTITY[model]
    other = "es15s" if model == "es15" else "es15"
    if ident not in blob:
        raise RuntimeError(f"{path} is not {model} firmware (missing {ident!r})")
    if IDENTITY[other] in blob:
        raise RuntimeError(f"{path} looks like {other} firmware")
    if version is None:
        return
    needle = f"Sver:{version}".encode()
    if needle not in blob and f"Sver:{version}S".encode() not in blob:
        raise RuntimeError(f"{path} does not contain {needle!r}")


def prepare(model: str, version: str | None) -> dict:
    latest = status.latest_for(model)
    version = version or latest["latest"]
    url = status.zip_url(model, version)
    if status.http_head(url) != 200:
        raise RuntimeError(f"firmware zip missing: {url}")
    out = WORKDIR / model / version
    zip_path = out / Path(url).name
    download(url, zip_path)
    image = extract_hex(zip_path, out / "fw")
    verify_hex(image, model, version)
    result = {
        "model": model,
        "version": version,
        "latest": latest["latest"],
        "zip": url,
        "image": str(image),
        "workdir": str(WORKDIR),
        "flash": f"python3 {SCRIPT_DIR / 'flash.py'} --image {image}",
    }
    print(json.dumps(result, indent=2))
    return result


def self_check() -> int:
    for model in ("es15", "es15s"):
        result = prepare(model, None)
        assert Path(result["image"]).is_file()
    print("SELF-CHECK: ok")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", choices=("es15", "es15s"))
    parser.add_argument("--version", help="pin a version such as 1.10; default is latest")
    parser.add_argument("--self-check", action="store_true")
    args = parser.parse_args()
    if args.self_check:
        return self_check()
    if not args.model:
        raise RuntimeError("--model es15|es15s is required")
    prepare(args.model, args.version)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(1)
