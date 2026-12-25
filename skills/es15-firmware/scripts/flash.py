#!/usr/bin/env python3
"""Copy an ES15/ES15S HEX onto the DFU disk and wait for .RDY."""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import prepare
import status

MNT = Path("/tmp/es15-dfu")
DEST_NAME = {"es15": "ES15APP.HEX", "es15s": "ES15SAPP.HEX"}
MAX_TRIES = 5


def run(cmd: list[str], timeout: int = 30) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, text=True, capture_output=True, timeout=timeout)


def dfu_disk() -> dict:
    info = status.detect()
    if info.get("mode") != "dfu" or not info.get("device"):
        raise RuntimeError(info.get("miss") or f"not in DFU mode (mode={info.get('mode')})")
    return info


def mounted_target(device: str) -> str | None:
    proc = run(["findmnt", "-n", "-o", "TARGET", device])
    target = proc.stdout.strip()
    return target or None


def unmount(device: str) -> None:
    target = mounted_target(device)
    if not target:
        return
    proc = run(["udisksctl", "unmount", "-b", device])
    if proc.returncode == 0:
        return
    umount = shutil.which("umount")
    if umount and os.geteuid() == 0:
        run([umount, target])
        return
    pkexec = shutil.which("pkexec")
    if pkexec:
        proc = run([pkexec, "umount", target], timeout=60)
        if proc.returncode == 0:
            return
    raise RuntimeError(proc.stderr.strip() or f"failed to unmount {device}")


def mount_msdos(device: str) -> Path:
    unmount(device)
    MNT.mkdir(parents=True, exist_ok=True)
    uid, gid = os.getuid(), os.getgid()
    cmd = ["mount", "-t", "msdos", "-o", f"uid={uid},gid={gid}", device, str(MNT)]
    if os.geteuid() != 0:
        pkexec = shutil.which("pkexec")
        if not pkexec:
            raise RuntimeError("need root or pkexec to mount the DFU disk as msdos")
        cmd = [pkexec, *cmd]
    proc = run(cmd, timeout=60)
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or proc.stdout.strip() or "msdos mount failed")
    return MNT


def names(root: Path) -> list[str]:
    return sorted(p.name for p in root.iterdir())


def find_ext(root: Path, ext: str) -> Path | None:
    want = ext.lower()
    for path in root.iterdir():
        if path.is_file() and path.suffix.lower() == want:
            return path
    return None


def copy_hex(image: Path, dest: Path) -> None:
    dest.write_bytes(image.read_bytes())
    with dest.open("rb") as fh:
        os.fsync(fh.fileno())
    fd = os.open(dest.parent, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def wait_result(timeout_s: int = 25) -> dict:
    deadline = time.time() + timeout_s
    last = {}
    while time.time() < deadline:
        try:
            info = dfu_disk()
        except RuntimeError as exc:
            last = {"wait": str(exc)}
            time.sleep(1)
            continue
        device = info["device"]
        try:
            root = mount_msdos(device)
        except RuntimeError:
            time.sleep(1)
            continue
        listing = names(root)
        rdy = find_ext(root, ".rdy")
        err = find_ext(root, ".err")
        hexfile = find_ext(root, ".hex")
        last = {
            "device": device,
            "label": info.get("disks", [{}])[0].get("label"),
            "files": listing,
            "rdy": None if rdy is None else rdy.name,
            "err": None if err is None else err.name,
            "hex": None if hexfile is None else hexfile.name,
        }
        if rdy is not None:
            last["result"] = "RDY"
            return last
        if hexfile is None and err is not None:
            last["result"] = "ERR"
            return last
        time.sleep(1)
    last["result"] = "TIMEOUT"
    return last


def flash(image: Path) -> dict:
    info = dfu_disk()
    model = info["model"]
    prepare.verify_hex(image, model)
    dest_name = DEST_NAME[model]
    attempts = []
    for attempt in range(1, MAX_TRIES + 1):
        info = dfu_disk()
        root = mount_msdos(info["device"])
        # Leave any existing .ERR in place; Miniware DFU often accepts the next copy.
        copy_hex(image, root / dest_name)
        unmount(info["device"])
        outcome = wait_result()
        outcome["attempt"] = attempt
        attempts.append(outcome)
        if outcome.get("result") == "RDY":
            result = {
                "result": "RDY",
                "model": model,
                "image": str(image),
                "attempts": attempts,
            }
            print(json.dumps(result, indent=2))
            return result
    result = {
        "result": attempts[-1].get("result", "ERR") if attempts else "ERR",
        "model": model,
        "image": str(image),
        "attempts": attempts,
    }
    print(json.dumps(result, indent=2))
    raise RuntimeError(f"flash did not reach RDY after {MAX_TRIES} copies")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", required=True, help="path to verified ES15/ES15S .hex")
    args = parser.parse_args()
    image = Path(args.image).expanduser().resolve()
    if not image.is_file():
        raise RuntimeError(f"missing image: {image}")
    flash(image)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(1)
