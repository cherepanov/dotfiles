# mpv

Personal player config. Not installed automatically — review, then symlink:

```bash
mkdir -p ~/.config/mpv
cp -a ~/.config/mpv/mpv.conf ~/.config/mpv/mpv.conf.bak.$(date +%Y%m%d) 2>/dev/null || true
cp -a ~/.config/mpv/input.conf ~/.config/mpv/input.conf.bak.$(date +%Y%m%d) 2>/dev/null || true
ln -sf ~/dotfiles/mpv/mpv.conf ~/.config/mpv/mpv.conf
ln -sf ~/dotfiles/mpv/input.conf ~/.config/mpv/input.conf
```

## Source of truth

Published from **live** `~/.config/mpv` (Nov 2026), not the older `_staged/mpv` draft (May 2025 example-file mashup).

## `mpv.conf` customizations

| Setting | Why |
|---------|-----|
| `save-position-on-quit` | Resume where you left off |
| `hwdec=vaapi` + `gpu-hwdec-interop=vaapi` | Intel Arc: keep 4K decode on the iGPU |
| `[downscale-large]` (`height > 1080`) | Bilinear + fewer scaling extras for 4K→panel |

## `input.conf` customizations

| Key | Action |
|-----|--------|
| `(`/`)` | Fine playback speed (−/+ ~10%) |
| `UP`/`DOWN` | Next/prev chapter (replaces default ±60s seek) |
| `F1` | Toggle `loudnorm` (~−16 LUFS) |
| `F2` | Toggle 5.1→stereo `pan` downmix |

Stock example bindings and the full commented template are **not** copied in.

## Dropped vs `_staged/mpv`

| Dropped | Reason |
|---------|--------|
| Distro `mpv.conf` example comments | Noise; not settings |
| `fs=yes`, `ontop=yes` | Not in live config anymore |
| `vo=gpu`, `gpu-api=vulkan`, global bicubic / tone-mapping | Replaced by lean VAAPI + profile |
| Always-on stereo / normalize-downmix / `audio-file-auto` | Live relies on F1/F2 toggles instead |
| `mplayer-input.conf` | Unchanged upstream doc copy (`/usr/share/doc/mpv/`) |

## Layout

| File | Purpose |
|------|---------|
| `mpv.conf` | Decode + downscale profile |
| `input.conf` | Key overrides only |
