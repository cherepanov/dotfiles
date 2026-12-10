#!/usr/bin/env bash
# Import Ubuntu/GNOME keybindings into COSMIC (was ~/cm_sh.sh).
# Writes:
#   ~/.config/cosmic/com.system76.CosmicSettings.Shortcuts/v1/custom
#   ~/.config/cosmic/com.system76.CosmicComp/v1/xkb_config  (Caps Lock = layout switch)
set -euo pipefail

DISABLE_OLD_KEYS="no"

for arg in "$@"; do
    case "$arg" in
        --disable-old-keys|-d)
            DISABLE_OLD_KEYS="yes"
            ;;
        --help|-h)
            echo "Usage: $0 [--disable-old-keys|-d]"
            echo "  --disable-old-keys, -d   Disable duplicate built-in COSMIC shortcuts (e.g. Super+Q, Super+M, Super+T)"
            echo "Also writes CosmicComp xkb_config: Caps Lock toggles layouts (grp:caps_toggle)."
            exit 0
            ;;
        *)
            echo "Unknown option: $arg (use --help for usage)"
            exit 1
            ;;
    esac
done

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/cosmic/com.system76.CosmicSettings.Shortcuts/v1"
CUSTOM_FILE="$CONFIG_DIR/custom"
DEFAULTS_FILE="/usr/share/cosmic/com.system76.CosmicSettings.Shortcuts/v1/defaults"
XKB_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/cosmic/com.system76.CosmicComp/v1"
XKB_FILE="$XKB_DIR/xkb_config"

mkdir -p "$CONFIG_DIR"

# 1. Back up existing COSMIC custom shortcuts if present
if [[ -f "$CUSTOM_FILE" ]]; then
    BACKUP_FILE="${CUSTOM_FILE}.bak.$(date +%Y%m%d_%H%M%S)"
    cp "$CUSTOM_FILE" "$BACKUP_FILE"
    echo "Backed up existing COSMIC shortcuts to: $BACKUP_FILE"
fi

# 2. Check whether this COSMIC build supports TileWindow snapping
SUPPORTS_TILE_WINDOW="no"
if [[ -f "$DEFAULTS_FILE" ]] && grep -q "TileWindow" "$DEFAULTS_FILE"; then
    SUPPORTS_TILE_WINDOW="yes"
fi

# 3. Generate COSMIC RON file
python3 - "$CUSTOM_FILE" "$SUPPORTS_TILE_WINDOW" "$DISABLE_OLD_KEYS" << 'PYEOF'
import subprocess
import sys
import re

output_path = sys.argv[1]
supports_tile = sys.argv[2] == "yes"
disable_old = sys.argv[3] == "yes"

DISABLE_DUPLICATES_BLOCK = """    // --- Disable Duplicate COSMIC Defaults (--disable-old-keys) ---
    (modifiers: [Super], key: "t"): Disable,
    (modifiers: [Super], key: "q"): Disable,
    (modifiers: [Super], key: "m"): Disable,
    (modifiers: [Super], key: "F11"): Disable,
    (modifiers: [Super], key: "h"): Disable,
    (modifiers: [Super, Ctrl], key: "Up"): Disable,
    (modifiers: [Super, Ctrl], key: "Down"): Disable,
""" if disable_old else ""

# Always disable keys that directly conflict with the new Ubuntu bindings on the exact same key combo
CONFLICT_OVERRIDE_BLOCK = """    // --- Disable Directly Overridden COSMIC Keys ---
    (modifiers: [Super], key: "l"): Disable,
    (modifiers: [Super], key: "Left"): Disable,
    (modifiers: [Super], key: "Right"): Disable,
    (modifiers: [Super], key: "Up"): Disable,
    (modifiers: [Super], key: "Down"): Disable,"""

TILE_BLOCK = """    // --- Ubuntu Window Snapping (Super + Left/Right) ---
    (
        modifiers: [Super],
        key: "Left",
    ): TileWindow(Left),
    (
        modifiers: [Super],
        key: "Right",
    ): TileWindow(Right),""" if supports_tile else """    // --- Window Move Fallback (TileWindow unsupported on this COSMIC build) ---
    (
        modifiers: [Super],
        key: "Left",
    ): Move(Left),
    (
        modifiers: [Super],
        key: "Right",
    ): Move(Right),"""

BASE_UBUNTU_SHORTCUTS = f"""{DISABLE_DUPLICATES_BLOCK}{CONFLICT_OVERRIDE_BLOCK}

    // --- Ubuntu GNOME Defaults ---
    (
        modifiers: [Ctrl, Alt],
        key: "t",
        description: Some("Open Terminal"),
    ): Spawn("cosmic-term"),
    (
        modifiers: [Super],
        key: "l",
        description: Some("Lock Screen"),
    ): Spawn("loginctl lock-session"),
    (
        modifiers: [Alt],
        key: "F4",
    ): Close,

{TILE_BLOCK}
    (
        modifiers: [Super],
        key: "Up",
    ): Maximize,
    (
        modifiers: [Super],
        key: "Down",
    ): Minimize,
    (
        modifiers: [Super],
        key: "h",
    ): Minimize,
    (
        modifiers: [],
        key: "F11",
    ): Fullscreen,
    (
        modifiers: [Ctrl, Alt],
        key: "Up",
    ): PreviousWorkspace,
    (
        modifiers: [Ctrl, Alt],
        key: "Down",
    ): NextWorkspace,
    (
        modifiers: [Shift, Super],
        key: "Page_Up",
    ): MoveToPreviousWorkspace,
    (
        modifiers: [Shift, Super],
        key: "Page_Down",
    ): MoveToNextWorkspace,"""

MOD_MAP = {
    "control": "Ctrl",
    "ctrl": "Ctrl",
    "primary": "Ctrl",
    "alt": "Alt",
    "mod1": "Alt",
    "super": "Super",
    "mod4": "Super",
    "shift": "Shift",
}

KEY_MAP = {
    "return": "Return",
    "enter": "Return",
    "space": "space",
    "escape": "Escape",
    "esc": "Escape",
    "tab": "Tab",
    "backspace": "BackSpace",
    "delete": "Delete",
    "up": "Up",
    "down": "Down",
    "left": "Left",
    "right": "Right",
    "page_up": "Page_Up",
    "page_down": "Page_Down",
    "home": "Home",
    "end": "End",
    "print": "Print",
    "calculator": "XF86Calculator",
}

def run_cmd(cmd):
    try:
        return subprocess.check_output(cmd, stderr=subprocess.DEVNULL, text=True).strip()
    except Exception:
        return ""

def parse_gnome_binding(binding):
    raw_mods = re.findall(r"<([^>]+)>", binding)
    key = re.sub(r"<[^>]+>", "", binding).strip()
    if not key or key.lower() == "disabled":
        return None, None

    cosmic_mods = []
    for m in raw_mods:
        mapped = MOD_MAP.get(m.lower())
        if mapped and mapped not in cosmic_mods:
            cosmic_mods.append(mapped)

    if len(key) == 1:
        cosmic_key = key.lower()
    else:
        cosmic_key = KEY_MAP.get(key.lower(), key)

    return cosmic_mods, cosmic_key

def escape_ron_str(s):
    return s.replace("\\", "\\\\").replace('"', '\\"')

custom_entries = []
base_path = "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/"
subdirs = run_cmd(["dconf", "list", base_path]).splitlines()

for sub in subdirs:
    if not sub.endswith("/"):
        continue
    full_path = base_path + sub
    name = run_cmd(["dconf", "read", full_path + "name"]).strip("'")
    command = run_cmd(["dconf", "read", full_path + "command"]).strip("'")
    binding = run_cmd(["dconf", "read", full_path + "binding"]).strip("'")

    if not command or not binding:
        continue

    mods, key = parse_gnome_binding(binding)
    if not key:
        print(f"Skipping '{name}': unsupported or empty binding '{binding}'")
        continue

    mods_str = ", ".join(mods)
    escaped_key = escape_ron_str(key)
    desc_str = f'\n        description: Some("{escape_ron_str(name)}"),' if name else ""
    cmd_escaped = escape_ron_str(command)

    disable_line = f'    (modifiers: [{mods_str}], key: "{escaped_key}"): Disable,\n' if disable_old else ""
    entry = f"""{disable_line}    (
        modifiers: [{mods_str}],
        key: "{escaped_key}",{desc_str}
    ): Spawn("{cmd_escaped}"),"""
    custom_entries.append(entry)
    print(f"Imported custom shortcut: {name or command} ({binding} -> [{mods_str}] + {key})")

with open(output_path, "w", encoding="utf-8") as f:
    f.write("{\n")
    f.write(BASE_UBUNTU_SHORTCUTS + "\n")
    if custom_entries:
        f.write("\n    // --- Imported User Custom Shortcuts from GNOME dconf ---\n")
        f.write("\n".join(custom_entries) + "\n")
    f.write("}\n")
PYEOF

if [[ "$DISABLE_OLD_KEYS" == "yes" ]]; then
    echo "Mode: Disabled duplicate COSMIC shortcuts (--disable-old-keys)."
else
    echo "Mode: Kept duplicate COSMIC shortcuts active alongside Ubuntu shortcuts (pass --disable-old-keys to disable them)."
fi

echo "Saved combined shortcuts to: $CUSTOM_FILE"

# --- Cosmic XKB: Caps Lock switches layouts (not a Shortcuts RON binding) ---
mkdir -p "$XKB_DIR"
if [[ -f $XKB_FILE ]]; then
    XKB_BACKUP="${XKB_FILE}.bak.$(date +%Y%m%d_%H%M%S)"
    cp "$XKB_FILE" "$XKB_BACKUP"
    echo "Backed up existing Cosmic XKB config to: $XKB_BACKUP"
fi

LAYOUTS=$(
    python3 - "$XKB_FILE" <<'PY'
import re, subprocess, sys

out = sys.argv[1]
try:
    raw = subprocess.check_output(
        ["gsettings", "get", "org.gnome.desktop.input-sources", "sources"],
        stderr=subprocess.DEVNULL, text=True,
    ).strip()
except Exception:
    raw = ""
layouts = re.findall(r"\('xkb',\s*'([^']+)'\)", raw)
# Caps Lock group toggle needs ≥2 layouts; default matches this machine.
if len(layouts) < 2:
    layouts = ["us", "ru"]
layout = ",".join(layouts)
variant = "," * (len(layouts) - 1)
with open(out, "w", encoding="utf-8") as f:
    f.write(
        "(\n"
        '    rules: "",\n'
        '    model: "pc105",\n'
        f'    layout: "{layout}",\n'
        f'    variant: "{variant}",\n'
        '    options: Some("grp:caps_toggle"),\n'
        "    repeat_delay: 600,\n"
        "    repeat_rate: 25,\n"
        ")\n"
    )
print(layout)
PY
)
echo "Saved Cosmic XKB (Caps Lock layout switch) to: $XKB_FILE (layout=$LAYOUTS)"
echo "Re-login (or restart cosmic-comp) for XKB changes to apply."

