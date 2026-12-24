# AGENTS.md

Personal configs and small system scripts. Prefer the smallest publishable diff; leave install to the human (symlink after review).

## Layout

| Path | Role |
|------|------|
| `bin/` | Installers and standalone scripts |
| `bash/`, `mpv/`, `cosmic-de/`, … | Published configs + package `README.md` (not auto-installed) |
| `Kimax_BS-U35WF/` | Firmware skill + `backup/` (router archive) + `infra_replica/` (LAN sync install) |
| `xiaomi_15c/` | Redmi 15C (`dew`) post-flash skill: host check, debloat, F-Droid APKs, app lists |
| `skills/` | Personal agent skills; `skills/Makefile` links/unlinks one skill into `~/.agents/skills` |
| `etc/` | Templates installed under `/etc` by `bin/*` helpers |
| `_staged/` | Gitignored inbox of raw copies to inspect — not the publish target |

Package details: `bash/README.md`, `mpv/README.md`, `cosmic-de/README.md`, `Kimax_BS-U35WF/README.md`, root `README.md`.

## Kimax U35WF (OpenWrt)

→ [`Kimax_BS-U35WF/AGENTS.md`](Kimax_BS-U35WF/AGENTS.md)

## COSMIC patches

→ [`cosmic-de/AGENTS.md`](cosmic-de/AGENTS.md)

## Publish a config

When the user stages or asks to publish a home/config file:

1. **Inspect** live path (`~/…` or `~/.config/…`) and `_staged/<name>/` if present. Prefer **live** when it is newer or already leaner than the staged draft.
2. **Strip** distro skel, example-file comments, and unused upstream copies. Keep a minimal useful baseline only when the tool is worse without it (e.g. bash history + completion).
3. **Keep customs only.** Group with `# --- section ---` comments; one job per section.
4. **Portable paths:** `${HOME}` / `$HOME`, not `/home/<user>`; quote-safe PATH; guard optional tools with `command -v` when missing should be quiet.
5. **Package** under `<name>/` with a `README.md`: symlink install, what/why table, caveats, what was dropped vs staged/skel.
6. **Root layout:** add one row to the Layout table in `README.md`.
7. **Stop for review.** Do not commit, push, or symlink into the live home unless the user asks.

Done when: published files contain only intentional customs + section comments, package README explains install/caveats/drops, and git is left dirty for the human.

## Scripts (`bin/` / `etc/`)

Installers that touch the system live in `bin/`; file payloads they install live in `etc/`. Document usage in root `README.md`. Same review gate: no commit unless asked.

## Git

Leave the tree dirty for human review. Commit or push only after the user reviews the diff and explicitly asks. Never force-push `master`.
