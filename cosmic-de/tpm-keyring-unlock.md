# TPM keyring unlock (optional)

Not run by `install.sh`. Unlocks the GNOME login keyring after a fingerprint login on COSMIC, without blanking the keyring password. The password is sealed in the TPM to this machine's Secure Boot state (PCR 7). Upstream: [tpm-keyring-unlock](https://github.com/dmitriitimoshenko/tpm-keyring-unlock).

This matches the machine the script was written for: ThinkPad P16s Gen 3, Ubuntu, COSMIC via `greetd`, `gnome-keyring`, Goodix fingerprint through `/etc/pam.d/common-auth`, unencrypted ext4 root, Intel PTT at `/dev/tpmrm0`. An encrypted disk does not need this. Blank the keyring password instead. The seal is not a substitute for full-disk encryption: someone with the laptop can still boot it and unseal the secret.

## What the script does

`tpm-keyring-setup.sh` is re-run after each reboot. It stops at the first thing still unfinished.

| Boot | Script action |
|------|----------------|
| Unsigned kernel (`linux-image-unsigned-*`) | Point GRUB at the newest signed `linux-image-*` kernel. Same `xe.force_probe=7d55` command line. Reboot with Secure Boot still off. |
| Signed kernel, Secure Boot off | Check the iGPU is on `xe`, print the firmware clicks, reboot into ThinkPad Setup. |
| Signed kernel, Secure Boot on | Clone the upstream repo and start its `install.sh`. Setup defaults to `~/tpm-keyring-unlock`. This machine’s checkout is `~/opt/tpm-keyring-unlock`. |

The first GRUB edit saves the previous defaults as `/etc/default/grub.bak-tpm-keyring-setup`.

## Run

```bash
~/dotfiles/cosmic-de/tpm-keyring-setup.sh
```

Needs a terminal. It asks for sudo, then asks before each reboot.

### Firmware (second run)

ThinkPad Setup opens directly (`systemctl reboot --firmware-setup`):

1. **Security → Secure Boot → Restore Factory Keys.** Setup Mode means the key database is empty, so Secure Boot cannot turn on until those keys are back.
2. **Secure Boot: Enabled.**
3. **Allow Microsoft 3rd Party UEFI CA: Enabled.** Ubuntu's bootloader is signed with that certificate. The label is sometimes "Microsoft UEFI CA".

F10 saves and exits. An unsigned kernel in the GRUB menu fails the signature check. Leave it unselected.

If Ubuntu does not boot, or the screen stays black: power on, F1, **Security → Secure Boot → Disabled**, F10, then run the script again.

### Installer answers (third run)

On this question, type `n`:

```text
Let the reader try 3 times per prompt instead of once? [Y/n]
```

Enter means yes. Yes rewrites `gdm-fingerprint`, which COSMIC never reads, and then removes `pam_fprintd` from `common-auth`. That is the fingerprint login.

On `Proceed with all of the above?`, Enter accepts. The plan should name `cosmic-greeter`. Type the login password when it seals the keyring.

Log out and back in with a finger.

## Lock screen drops to a password

COSMIC lock and login share one PAM conversation (`cosmic-greeter` includes `common-auth`). Fingerprint runs first and blocks. The password field replaces it when `pam_fprintd` gives up, and the password box stays hidden while a finger is still expected.

The package line is one try and 10 seconds, so a missed press or a short wait shows the password field. This machine uses five tries and 30 seconds each. Options have to sit before any `#`. The old backup line put `max-tries=15 timeout=3` after a `#`, so those numbers never reached the module.

```bash
sudo sed -i 's/pam_fprintd.so max-tries=1 timeout=10 # debug/pam_fprintd.so max-tries=5 timeout=30/' /usr/share/pam-configs/fprintd
sudo pam-auth-update --package
grep fprintd /etc/pam.d/common-auth
```

The next lock reads it. A `libpam-fprintd` upgrade can restore the profile file. `pam-auth-update` keeps option changes it finds in `common-auth`, so check the grep after an upgrade. The cost of the longer wait is that a password you actually want to type waits until those tries are used up.

## Fingerprint disappeared after install

The installer records that it disabled the `fprintd` PAM profile. Put it back, then apply the five-try line above if the profile file is back to `max-tries=1 timeout=10`:

```bash
sudo pam-auth-update --enable fprintd
```

Re-running `install.sh` can offer to disable the profile again. Answer so `pam_fprintd` stays in `common-auth`.

## Keyring password after the finger works

The session lock runs `cosmic-greeter` as the logged-in user. `/usr/local/sbin/tpm-keyring-unseal` is mode `0700` and owned by root, so the lock screen cannot run it (`exit 127` in the journal) and the keyring password is not injected. The greetd login at boot runs that stack as root, so unseal can work there. The helper stays root-only on purpose. This guide does not change that.

## Later: Secure Boot change breaks the seal

The password is sealed to **PCR 7** (Secure Boot state). Anything that changes that measurement invalidates the seal. Fingerprint login still works; the keyring prompt comes back because unseal fails.

Seen on this machine after an SB/MOK change, and again after a UEFI dbx update:

```text
pam_tpm_keyring_authtok: PAM_AUTHTOK not set yet, attempting TPM keyring unseal
Esys_Unseal … policy check failed (0x99D)
tpm-keyring-unseal helper produced no usable output (exit 1)
```

Typical causes: Restore Factory Keys, enroll/remove a MOK, shim/grub or firmware Secure Boot DB/dbx change. Ordinary boots of a kernel still signed by the same enrolled key leave PCR 7 unchanged.

A password login still unlocks the keyring, so the prompt can wait until the next fingerprint login.

### UEFI dbx update

fwupd can install a Microsoft dbx update that lands on the next reboot. PCR 7 measures dbx, so the seal from before that reboot fails.

Seen here on 22–23 Dec 2026: dbx `20250902` → `20260707`. After the 22 Dec reboot, firmware dbx grew from 431 hashes to 445, including `2ea557c4…` (the 20260707 device checksum). The 18 Dec seal then failed at the 23 Dec fingerprint login. The 22 Dec login was a password, which hid the prompt.

fwupd history can still record the install as failed:

```text
Update State:       Failed
Update Error:       failed to run update on reboot: expected 20260707 and got (null)
```

That is a fwupd version-check miss. `fwupdmgr get-devices` showing UEFI dbx `20260707` means the revocations landed. Re-seal after that reboot.

```bash
fwupdmgr get-history
fwupdmgr get-devices
journalctl -b -g 'policy check failed|keyring auto-unlock'
```

### Restore

Setup treats the running kernel as signed when `/boot/vmlinuz-$(uname -r)` has a PE signature. A MOK-signed `linux-image-unsigned-*` image counts. The reseal helper stays root-only, so the restore script checks that the file exists.

This machine’s upstream checkout is `~/opt/tpm-keyring-unlock`. The scripts still default to `~/tpm-keyring-unlock`:

```bash
TPM_KEYRING_REPO="$HOME/opt/tpm-keyring-unlock" ~/dotfiles/cosmic-de/tpm-keyring-reseal.sh
```

Checks Secure Boot, shows current PCR 7, probes `tpm-keyring-unseal`, then runs upstream `bin/seal.sh`. Type the GNOME login keyring password (usually the login password). Log out and back in with a finger.

Equivalent one-liner if the probe is unnecessary: `~/opt/tpm-keyring-unlock/bin/seal.sh`.
