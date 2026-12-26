# dotfiles

Personal configs and small system scripts.

## Layout

| Path | Description |
|------|-------------|
| `bin/` | Installers and standalone scripts. |
| `bash/` | Interactive `bashrc` (+ README; not auto-installed). |
| `mpv/` | `mpv` player config (+ README; not auto-installed). |
| `cosmic-de/` | Ubuntu COSMIC install + shortcuts import (+ README; lid/tb stay in `bin/`/`etc/`; optional TPM keyring guide; patched `cosmic-osd` under `osd/`, event list in `osd/EVENTS.md`; patched `cosmic-settings` under `settings/`). |
| `Kimax_BS-U35WF/` | OpenWrt full-backup script for Kimax BS-U35WF (+ README). |
| `xiaomi_15c/` | Redmi 15C (`dew`) HyperOS post-flash setup skill + scripts (+ README). |
| `inference/arc/` | Intel Arc iGPU LLM setup (llama.cpp SYCL, OpenVINO) and model launcher (+ README). |
| `skills/` | Personal agent skills (+ Makefile to symlink/unsymlink one skill into `~/.agents/skills`). |
| `etc/` | Templates installed under `/etc` by `bin/*` helpers. |
| `patches/` | Diffs applied by `bin/` installers. |

## Lid close → suspend (COSMIC / dock)

`logind` suspends on lid close (including docked / on AC). COSMIC greeter locks as part of sleep. The old udev `SW_LID` rule is removed on install — lid switch has no udev change uevents here; logind watches the input device.

```bash
sudo ~/dotfiles/bin/install-lid-suspend.sh
```

File: `etc/systemd/logind.conf.d/50-lid-suspend.conf`.

## Secure Boot signing for unsigned kernels

Mainline `linux-image-unsigned-*` images have no PE signature. With Secure Boot on, shim refuses them. The kernel key is `/var/lib/shim-signed/mok/kernel.der` (private half: `kernel.priv`), created the first time the script runs. That is not `MOK.der`: Ubuntu's module key includes the EKU `1.3.6.1.4.1.2312.16.1.2`, and shim skips any MokList certificate that has it, which shows up in GRUB as `bad shim lock signature`. Ubuntu kernels that already have a signature are left alone. In-tree modules on those mainline builds are already signed by the key baked into the image, so only `vmlinuz` is signed here.

```bash
sudo ~/dotfiles/bin/install-kernel-mok-sign.sh          # install /etc/kernel/postinst.d/zz-sign-mok
sudo ~/dotfiles/bin/install-kernel-mok-sign.sh sign     # sign unsigned kernels already in /boot
```

`install` copies `etc/kernel/postinst.d/zz-sign-mok`. Each later unsigned kernel is signed during package install, and `GRUB_DEFAULT` is pointed at it. `sign` does not copy that hook. Until `install` has been run, `/etc/kernel/postinst.d/zz-sign-mok` still signs with `MOK.der`, and the next kernel package fails Secure Boot the same way.

`sign` signs every unsigned `/boot/vmlinuz-*` now. It changes `GRUB_DEFAULT` only when the newest installed kernel was one of those unsigned images, then runs `update-grub`. `sbverify --list` exits 0 even when the image has no signature, so the script treats an image as signed only when that command prints a `signature` line. Mainline `linux-image-unsigned` images have no such line; Ubuntu kernels do.

This shim only publishes the shim lock protocol, so GRUB verifies the kernel with that and trusts MokList. A signature from `MOK.der` fails that check. `kernel.der` does not. The hook also sets the PE `MajorImageVersion` to 0 before signing, so a GRUB that does publish the image-loader protocol does not hand the image to firmware `LoadImage` (that check ignores MokList). Ubuntu kernels signed by Canonical are left unchanged. `you need to load the kernel first` is the next line after that check fails.

### MokManager

The blue screen is not a firmware menu. Shim opens it only when a key import is queued (`MokNew`). No queued key means no blue screen: boot goes straight to GRUB.

`install` and `sign` queue the key when `mokutil --test-key` says it is not enrolled. `mokutil --import` asks for a one-time password. That password is not the login password. If the key is already in the enrollment request, the script does not import again and still signs.

Reboot and use the blue screen before the Ubuntu logo:

1. **Enroll MOK** (not Continue boot).
2. **Continue**, then **Yes**.
3. Enter the one-time password from `mokutil --import`.
4. Reboot from that screen.

**Continue boot** leaves the request queued, so the screen comes back on the next reboot. After a successful enroll, the screen stops appearing.

If the blue screen never shows, nothing is queued. `mokutil --list-new` is empty and there is no `MokNew-*` under `/sys/firmware/efi/efivars/`. Run `sign` again, set a new one-time password, and reboot. The Ubuntu boot entry must stay on `\EFI\ubuntu\shimx64.efi`. A direct GRUB entry never starts MokManager.

Until that enroll succeeds, pick the Ubuntu-signed kernel from the GRUB menu (5 seconds). Right now that is `Ubuntu, with Linux 7.3.0-15-generic`. A black screen after a rejected kernel is cleared in ThinkPad Setup: F1, Security → Secure Boot → Disabled, then F10.

Hook template: `etc/kernel/postinst.d/zz-sign-mok`.

## VirtualBox modules and Secure Boot

Mainline kernels can leave lockdown at `[none]` and still set `module.sig_enforce`. Unsigned `vboxdrv` then fails with `Loading of unsigned module is rejected`. `vboxconfig` builds the modules and, on that lockdown state, skips signing. Sign them with the module MOK (`/var/lib/shim-signed/mok/MOK.der`), not `kernel.der`.

```bash
sudo ~/dotfiles/bin/sign-vbox-modules.sh
```

The script rebuilds the modules only when `/lib/modules/$(uname -r)/misc/vboxdrv.ko` is missing, signs any unsigned `vbox*.ko` with the kernel `CONFIG_MODULE_SIG_HASH` (sha512 here), and loads them. Re-run it after `vboxconfig`, a VirtualBox upgrade, or a kernel change. The module key is already enrolled on this machine; the script exits if it is not.

## VTune drivers and Secure Boot

`dpkg-reconfigure intel-oneapi-vtune` builds the sampling drivers with the default `gcc`. A mainline kernel built by `gcc-16` then fails with `unrecognized command-line option '-fdiagnostics-show-context=2'`. The same mainline kernels set `module.sig_enforce`, so the rebuilt `.ko` files also have to be signed with the module MOK (`/var/lib/shim-signed/mok/MOK.der`), not `kernel.der`.

```bash
sudo ~/dotfiles/bin/install-vtune-drivers.sh
```

The script reads the compiler from `/boot/config-$(uname -r)`, builds with that compiler, signs every VTune `.ko`, installs the `sep5` boot service, and points `/usr/local/sbin/sep5-load.sh` at the same compiler for later rebuilds. On this host the 7.3 and 7.4 headers already replaced `rdmsr_safe_on_cpu` with `rdmsrq_safe_on_cpu` and moved `irq_cpustat_t` counters into `counts[]`. The script patches VTune 2026.8 SoC Watch for those headers before the build (`patches/vtune/socwatch-msr-on-cpu.patch`, `patches/vtune/socwatch-irq-cpustat.patch`). If SoC Watch still fails, the incomplete `socwatch/drivers` directory is dropped so `sep5` can load. Re-run the script after a kernel change or a VTune package upgrade. If it adds you to group `vtune`, log out and back in before starting a collection.

## `bin/tb-wakeup-off.sh`

Stops **Thunderbolt / USB-C hotplug** from waking the laptop during suspend (common with docks like Dell **WD22TB4** on Intel Core Ultra TB ports).

Touches ACPI wake names (`TXHC`, `TDM0/1`, `TRP*`) and PCI `power/wakeup` for `00:0d.*` and the TB bridge when present.

### Install

```bash
git clone git@github.com:cherepanov/dotfiles.git ~/dotfiles
chmod +x ~/dotfiles/bin/tb-wakeup-off.sh
chmod +x ~/dotfiles/bin/reinstall-tb-wakeup-service.sh
# if you previously used ~/tb-wakeup-off.sh with permanent mode:
sudo ~/dotfiles/bin/reinstall-tb-wakeup-service.sh
```

### Usage

```bash
~/dotfiles/bin/tb-wakeup-off.sh status      # no sudo
~/dotfiles/bin/tb-wakeup-off.sh temporal    # until reboot
~/dotfiles/bin/tb-wakeup-off.sh permanent   # systemd oneshot on boot
~/dotfiles/bin/tb-wakeup-off.sh uninstall   # remove unit + restore wake settings
```

`permanent` writes `tb-wakeup-off.service` with `ExecStart` pointing at **the path of the script when you run it**. Keep the clone at a fixed location, or re-run `permanent` after moving the repo.

### Notes

- Needs **sudo** for `temporal`, `permanent`, and `uninstall`.
- Try `temporal` before `permanent`; disabling TB wake may also stop wake-from-dock keyboard/mouse depending on firmware.
- State for restore is stored in `/var/lib/tb-wakeup-off`.