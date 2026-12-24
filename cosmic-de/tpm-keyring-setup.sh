#!/usr/bin/env bash
# Optional COSMIC step. Not run by install.sh. Guide: tpm-keyring-unlock.md
# Get this ThinkPad ready for tpm-keyring-unlock, then start its installer.
# Re-run it after every reboot. Firmware clicks are printed, not performed.
#
#   1. unsigned kernel     -> GRUB defaults to the signed kernel, then reboot
#   2. signed kernel, SB off -> you enable Secure Boot, reboot from firmware
#   3. signed kernel, SB on  -> clone the repo and exec install.sh

set -euo pipefail

REPO="${TPM_KEYRING_REPO:-$HOME/tpm-keyring-unlock}"
REPO_URL="https://github.com/dmitriitimoshenko/tpm-keyring-unlock.git"
GRUB_FILE="/etc/default/grub"
GRUB_BACKUP="/etc/default/grub.bak-tpm-keyring-setup"
GPU="0000:00:02.0"

say() { printf '  %s\n' "$1"; }
warn() { printf '  ! %s\n' "$1" >&2; }
die() { printf 'error: %s\n' "$1" >&2; exit 1; }

pause() {
  printf '\n  %s ' "${1:-Press Enter to continue.}"
  read -r _ || true
  printf '\n'
}

# Empty answer is no. Reboots are not taken by accident.
confirm() {
  local reply=""
  printf '  %s [y/N] ' "$1"
  read -r reply || true
  [[ "$reply" =~ ^[Yy]$ ]]
}

signed_kver() {
  local pkg kver found=""
  while read -r pkg; do
    [[ "$pkg" =~ ^linux-image-([0-9].*)$ ]] || continue
    kver="${BASH_REMATCH[1]}"
    [[ -e "/boot/vmlinuz-$kver" ]] || continue
    found="$kver"
  done < <(dpkg-query -W -f '${Package}\n' 'linux-image-*' 2>/dev/null | sort -V)
  [[ -n "$found" ]] || return 1
  printf '%s\n' "$found"
}

kernel_is_signed() {
  local img="/boot/vmlinuz-$(uname -r)"
  # Package name is the wrong test here: this machine boots MOK-signed
  # linux-image-unsigned-* images. sbverify --list exits 0 with no signature,
  # so only a printed signature line counts.
  [[ -e "$img" ]] || return 1
  command -v sbverify >/dev/null || return 1
  sbverify --list "$img" 2>/dev/null | grep -q '^signature '
}

sb_enabled() {
  mokutil --sb-state 2>/dev/null | grep -qi 'SecureBoot enabled'
}

# "Advanced options for Ubuntu>Ubuntu, with Linux <kver>"
# Titles come from grub.cfg, so a wording change fails here instead of at boot.
grub_spec() {
  local kver="$1" cfg="$2" sub="" title=""
  [[ -r "$cfg" ]] || return 1
  sub=$(awk -F"'" '$0 ~ "^submenu " && $2 ~ /^Advanced options for Ubuntu/ { print $2; exit }' "$cfg")
  title=$(awk -F"'" -v k="$kver" '
    $0 ~ "^[[:space:]]*menuentry " && $2 ~ ("Linux " k "$") { print $2; exit }
  ' "$cfg")
  [[ -n "$sub" && -n "$title" ]] || return 1
  printf '%s>%s\n' "$sub" "$title"
}

grub_spec_live() {
  local kver="$1" cfg spec
  cfg=$(mktemp)
  # Redirection is the user's, so the copy stays readable. sudo cat is only
  # there because grub.cfg itself is root-only.
  if ! sudo cat /boot/grub/grub.cfg >"$cfg"; then
    rm -f "$cfg"
    return 1
  fi
  if ! spec=$(grub_spec "$kver" "$cfg"); then
    rm -f "$cfg"
    return 1
  fi
  rm -f "$cfg"
  printf '%s\n' "$spec"
}

ensure_grub_default() {
  local kver="$1" spec current desired
  if ! spec=$(grub_spec_live "$kver"); then
    say "GRUB has no menu entry for $kver yet. Regenerating."
    sudo update-grub
    spec=$(grub_spec_live "$kver") || die "GRUB still has no entry for Linux $kver"
  fi
  current=$(grep -E '^GRUB_DEFAULT=' "$GRUB_FILE" || true)
  desired="GRUB_DEFAULT=\"${spec}\""
  if [[ "$current" == "$desired" ]]; then
    say "GRUB already boots: $spec"
    return 0
  fi
  say "GRUB default is: ${current:-<missing>}"
  say "Changing it to:  $desired"
  sudo cp -n "$GRUB_FILE" "$GRUB_BACKUP" || true
  sudo sed -i "s|^GRUB_DEFAULT=.*|GRUB_DEFAULT=\"${spec}\"|" "$GRUB_FILE"
  grep -qxF "$desired" "$GRUB_FILE" || die "failed to write GRUB_DEFAULT"
  sudo update-grub
  say "Backup of the previous grub defaults: $GRUB_BACKUP"
}

gpu_line() {
  local drv
  drv=$(readlink -f "/sys/bus/pci/devices/$GPU/driver" 2>/dev/null || true)
  printf '%s\n' "${drv##*/}"
}

cmdline_has_xe_probe() {
  local cmd
  cmd=$(cat /proc/cmdline)
  [[ "$cmd" == *i915.force_probe=!7d55* && "$cmd" == *xe.force_probe=7d55* ]]
}

already_installed() {
  [[ -e /usr/local/sbin/tpm-keyring-unseal ]] \
    || [[ -e /lib/x86_64-linux-gnu/security/pam_tpm_keyring_authtok.so ]] \
    || [[ -e /usr/lib/x86_64-linux-gnu/security/pam_tpm_keyring_authtok.so ]]
}

show_bios() {
  cat <<'EOF'
  In ThinkPad Setup, which this reboot opens directly:

    Security  ->  Secure Boot
      1. Restore Factory Keys
         The machine is in Setup Mode, so the key database is empty.
         Secure Boot cannot turn on until the factory keys are back.
      2. Secure Boot: Enabled
      3. Allow Microsoft 3rd Party UEFI CA: Enabled
         Ubuntu's bootloader is signed with that certificate.
         The label is sometimes "Microsoft UEFI CA".

    F10 saves and exits.

  If a label is missing, those three are the whole change: factory keys
  restored, Secure Boot on, third-party Microsoft CA allowed.

  If Ubuntu then fails to boot, or the screen stays black:
    power on, F1, Security -> Secure Boot -> Disabled, F10.
    That returns you here with Secure Boot off. Run this script again.
EOF
}

stage_switch_kernel() {
  local kver="$1"
  printf '\nSigned kernel to boot: %s\n' "$kver"
  printf 'Running kernel:         %s (unsigned, Secure Boot will reject it)\n\n' "$(uname -r)"
  ensure_grub_default "$kver"
  cat <<EOF

  Next boot uses $kver, with the same xe.force_probe=7d55 command line.
  Log in and run this script again. If the desktop is up, that run
  sends you into firmware setup.

  Leave Secure Boot off for this reboot. Enabling it before this kernel
  has shown a desktop means a black screen can only be undone from F1.
EOF
  printf '\n'
  if confirm "Reboot into $kver now?"; then
    sudo systemctl reboot
  fi
  say "When you are ready: sudo systemctl reboot"
}

stage_firmware() {
  local kver="$1" drv
  printf '\nRunning the signed kernel %s, Secure Boot still off.\n' "$kver"
  drv=$(gpu_line)
  if [[ "$drv" == xe ]] && cmdline_has_xe_probe; then
    say "Graphics are on xe with the Meteor Lake probe flags."
  else
    warn "GPU driver is '${drv:-none}', or the xe probe flags are missing from the command line."
    warn "You can read this, so the display works. Stop if it looks wrong."
    confirm "Continue to Secure Boot setup anyway?" || die "stopped before firmware setup"
  fi
  printf '\n'
  show_bios
  printf '\n'
  if confirm "Reboot into firmware setup now?"; then
    sudo systemctl reboot --firmware-setup
  fi
  say "When you are ready: sudo systemctl reboot --firmware-setup"
  say "After the signed kernel boots with Secure Boot on, run this script again."
}

stage_install() {
  printf '\nSigned kernel %s, Secure Boot on.\n\n' "$(uname -r)"
  if already_installed; then
    say "tpm-keyring-unlock is already installed."
    say "Log out and back in with a finger. The keyring prompt should stay away."
    say "After a Secure Boot / PCR 7 change, re-seal with:"
    say "  $(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/tpm-keyring-reseal.sh"
    return 0
  fi
  if [[ -d "$REPO" ]]; then
    git -C "$REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
      || die "$REPO exists and is not a git checkout"
    say "Using existing checkout: $REPO"
  else
    say "Cloning $REPO_URL"
    git clone "$REPO_URL" "$REPO"
  fi
  [[ -f "$REPO/install.sh" ]] || die "missing $REPO/install.sh"
  cat <<'EOF'

  install.sh asks before it changes anything. One answer matters:

    Let the reader try 3 times per prompt instead of once? [Y/n]

  Type n. Enter means yes on that question. Yes rewrites gdm-fingerprint,
  which this login never uses, and then offers to take fingerprint out of
  common-auth. COSMIC reaches the reader through common-auth.

    Proceed with all of the above? [Y/n]

  Enter accepts. The plan should name cosmic-greeter. When it asks for
  the keyring password, type your login password.
EOF
  pause "Press Enter to start install.sh."
  cd "$REPO"
  exec bash ./install.sh
}

main() {
  local kver
  command -v mokutil >/dev/null || die "mokutil is not installed"
  [[ -e /dev/tpmrm0 ]] || die "no /dev/tpmrm0. Enable the TPM in firmware, then re-run."
  [[ -r "$GRUB_FILE" ]] || die "cannot read $GRUB_FILE"
  kver=$(signed_kver) || die "no signed linux-image package with a /boot/vmlinuz image"
  sudo -v

  printf '\ntpm-keyring setup\n'
  printf '  kernel:       %s (%s)\n' "$(uname -r)" "$(kernel_is_signed && printf signed || printf unsigned)"
  printf '  secure boot:  %s\n' "$(sb_enabled && printf enabled || printf disabled)"
  printf '  signed image: %s\n' "$kver"

  if ! kernel_is_signed; then
    sb_enabled && die "Secure Boot is on, but this kernel is unsigned. Reboot, pick Linux $kver from the GRUB menu, and run this script again."
    stage_switch_kernel "$kver"
  elif ! sb_enabled; then
    stage_firmware "$kver"
  else
    stage_install
  fi
}

main "$@"
