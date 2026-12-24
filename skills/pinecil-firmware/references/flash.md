# Flash commands

Work in `~/pinecil-firmware`. Default language is English (`EN`). Swap the two-letter code if the user wants another language.

## Latest stable

```bash
python3 ~/.agents/skills/pinecil-firmware/scripts/status.py --latest-only
python3 ~/.agents/skills/pinecil-firmware/scripts/prepare.py --model v2
# or: --model v1
```

`prepare.py --tag vX.YY` pins a tag. Use that for a pre-release only when the user asked for it.

## Enter flash mode

1. Unplug the iron. Leave the DC barrel jack empty.
2. Hold the rear `-` button.
3. Plug USB-C into the iron, keep holding 10–15 seconds, then release.
4. Screen stays black. Re-run `status.py`.

## Pinecil V2

Needs a data-capable cable. Prefer a direct port over a hub.

```bash
# from prepare.py JSON
sudo /path/to/blisp write -c bl70x --reset /path/to/Pinecilv2_EN.bin
```

If Blisp says device not found and `/dev/ttyACM*` exists:

```bash
sudo /path/to/blisp write -p /dev/ttyACM0 -c bl70x --reset /path/to/Pinecilv2_EN.bin
```

Never flash a `.dfu` or `.hex` onto V2.

## Pinecil V1

```bash
sudo apt-get install -y dfu-util   # only if missing
dfu-util -l
dfu-util -D /path/to/Pinecil_EN.dfu -a 0
```

Target the Internal Flash alt setting (`-a 0` on authentic V1). If `dfu-util` reports more than one DFU device, pass `-d 28e9:0189`.

## After flash

Unplug, plug back in normally, hold `-` ~2 seconds, confirm the version. Then re-run `status.py`. From IronOS v2.23 onward, BLE is off by default; enable it in Settings if a later BLE read is needed.
