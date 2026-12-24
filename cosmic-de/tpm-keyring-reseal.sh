#!/usr/bin/env bash
# Re-seal the GNOME login keyring after Secure Boot (PCR 7) drifts.
# Not run by install.sh. Guide: tpm-keyring-unlock.md
#
# Symptom: fingerprint login works, then the keyring password prompt returns.
# Journal: policy check failed / tpm-keyring-unseal … exit 1
# Also after a UEFI dbx update (fwupd may still label that install Failed).
#
#   ~/dotfiles/cosmic-de/tpm-keyring-reseal.sh

set -euo pipefail

REPO="${TPM_KEYRING_REPO:-$HOME/tpm-keyring-unlock}"
SEAL="$REPO/bin/seal.sh"
DATA_DIR="$HOME/.local/share/tpm-keyring-unlock"
HELPER="${TPM_KEYRING_HELPER:-/usr/local/sbin/tpm-keyring-unseal}"

die() { printf 'error: %s\n' "$1" >&2; exit 1; }
say() { printf '  %s\n' "$1"; }

sb_enabled() {
  mokutil --sb-state 2>/dev/null | grep -qi 'SecureBoot enabled'
}

main() {
  command -v mokutil >/dev/null || die "mokutil is not installed"
  command -v tpm2_pcrread >/dev/null || die "tpm2-tools is not installed"
  [[ -e /dev/tpmrm0 ]] || die "no /dev/tpmrm0 — enable the TPM in firmware"
  id -nG | grep -qw tss || die "user is not in group tss — log out/in after: sudo usermod -aG tss \$USER"
  sb_enabled || die "Secure Boot is off — turn it on before sealing (PCR 7 must match login)"
  # Helper is root-only (0700). The user cannot -x it; greetd and the probe use root.
  [[ -e "$HELPER" ]] || die "missing $HELPER — run tpm-keyring-setup.sh first"
  [[ -x "$SEAL" ]] || die "missing $SEAL — clone tpm-keyring-unlock into $REPO"
  [[ -t 0 ]] || die "run this from a terminal (seal.sh reads the password interactively)"

  printf '\ntpm-keyring reseal\n'
  printf '  secure boot:  enabled\n'
  printf '  pcr7:         '
  tpm2_pcrread sha256:7 2>/dev/null | awk '/7 :/{print $3; exit}'
  printf '  seal dir:     %s\n' "$DATA_DIR"
  if [[ -f "$DATA_DIR/seal.priv" ]]; then
    say "existing seal: $(stat -c '%y' "$DATA_DIR/seal.priv" 2>/dev/null | cut -d. -f1)"
  else
    say "no seal.priv yet — first seal"
  fi

  # Root-only helper; greetd runs it at login. A policy miss is the SB drift case.
  printf '\n'
  say "Probing unseal (sudo)…"
  if sudo "$HELPER" "$USER" >/dev/null; then
    say "Current seal still unseals. Re-seal only if you meant to replace the password."
  else
    say "Unseal failed — typical after Secure Boot / MOK / shim change (PCR 7)."
    say "Next step seals against the PCR 7 value above."
  fi

  printf '\n'
  say "seal.sh will ask for the GNOME login keyring password (usually the login password)."
  say "Overwrite? answer Y if a seal already exists."
  printf '\n'
  exec "$SEAL"
}

main "$@"
