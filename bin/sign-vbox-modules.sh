#!/usr/bin/env bash
# Sign VirtualBox host modules with the Ubuntu module MOK and load them.
# kernel.der is the wrong key: that pair signs vmlinuz. Modules use MOK.der.
set -euo pipefail

MOK_PRIV=${MOK_PRIV:-/var/lib/shim-signed/mok/MOK.priv}
MOK_DER=${MOK_DER:-/var/lib/shim-signed/mok/MOK.der}
KERN_VER=${KERN_VER:-$(uname -r)}
MODDIR=${MODDIR:-/lib/modules/$KERN_VER/misc}
CONFIG=${CONFIG:-/boot/config-$KERN_VER}
VBOXDRV=${VBOXDRV:-/usr/lib/virtualbox/vboxdrv.sh}
MODULES=(vboxdrv vboxnetflt vboxnetadp vboxpci)

usage() {
	cat <<EOF
Usage: sign-vbox-modules.sh

Sign unsigned VirtualBox modules for $KERN_VER with $MOK_DER,
then load them. Rebuilds the modules first when they are missing.

vboxconfig rebuilds unsigned .ko files and, on a mainline kernel with
lockdown [none], does not sign them. Re-run this script after vboxconfig
or a kernel change. See README.md, "VirtualBox modules and Secure Boot".
EOF
}

module_sig_hash() {
	local hash
	hash=$(sed -n 's/^CONFIG_MODULE_SIG_HASH="\(.*\)"/\1/p' "$CONFIG" 2>/dev/null || true)
	[[ -n $hash ]] || hash=sha512
	printf '%s\n' "$hash"
}

module_signer() {
	modinfo -F signer "$1" 2>/dev/null || true
}

needs_sign() {
	[[ -z $(module_signer "$1") ]]
}

present_modules() {
	local name
	for name in "${MODULES[@]}"; do
		if [[ -f $MODDIR/$name.ko ]]; then
			printf '%s\n' "$MODDIR/$name.ko"
		fi
	done
	return 0
}

require_tools() {
	local cmd
	for cmd in kmodsign modinfo modprobe mokutil openssl; do
		command -v "$cmd" >/dev/null 2>&1 || {
			echo "missing $cmd" >&2
			exit 1
		}
	done
}

ensure_modules() {
	local found
	found=$(present_modules)
	[[ -n $found ]] && return 0
	[[ -x $VBOXDRV ]] || {
		echo "VirtualBox modules missing under $MODDIR and $VBOXDRV is not installed" >&2
		exit 1
	}
	echo "Building VirtualBox modules for $KERN_VER"
	# setup rebuilds, then start. start fails while the .ko files are unsigned.
	"$VBOXDRV" setup || true
	found=$(present_modules)
	[[ -n $found ]] || {
		echo "VirtualBox modules still missing under $MODDIR" >&2
		exit 1
	}
}

ensure_mok() {
	local status
	[[ -f $MOK_PRIV && -f $MOK_DER ]] || {
		echo "Missing $MOK_PRIV or $MOK_DER" >&2
		exit 1
	}
	if openssl x509 -in "$MOK_DER" -inform DER -noout -text \
		| grep -q '1.3.6.1.4.1.2312.16.1.2'; then
		:
	else
		echo "Warning: $MOK_DER has no module-signing EKU; kernel module load may still reject it." >&2
	fi
	status=$(mokutil --test-key "$MOK_DER" 2>&1 || true)
	if [[ $status == *"is already enrolled"* ]]; then
		return 0
	fi
	echo "Module MOK is not enrolled:" >&2
	printf '%s\n' "$status" >&2
	exit 1
}

sign_modules() {
	local hash path
	hash=$(module_sig_hash)
	while IFS= read -r path; do
		[[ -n $path ]] || continue
		if needs_sign "$path"; then
			kmodsign "$hash" "$MOK_PRIV" "$MOK_DER" "$path"
			echo "Signed $path ($hash)"
		else
			echo "Already signed $path ($(module_signer "$path"))"
		fi
		if needs_sign "$path"; then
			echo "Signing $path left it unsigned" >&2
			exit 1
		fi
	done < <(present_modules)
}

module_loaded() {
	[[ -d /sys/module/$1 ]]
}

load_modules() {
	local name
	for name in vboxdrv vboxnetflt vboxnetadp; do
		[[ -f $MODDIR/$name.ko ]] || continue
		modprobe "$name"
	done
	[[ -f $MODDIR/vboxpci.ko ]] && modprobe vboxpci || true
	# sysfs, not `lsmod | grep -q`: grep -q exits on the first match and
	# lsmod dies with SIGPIPE, so pipefail reports 141 after a real load.
	module_loaded vboxdrv || {
		echo "vboxdrv did not load. Check: journalctl -k -b | grep -i unsigned" >&2
		exit 1
	}
}

self_check() {
	local tmp
	tmp=$(mktemp -d)
	trap 'rm -rf "$tmp"' RETURN
	printf 'CONFIG_MODULE_SIG_HASH="sha384"\n' >"$tmp/config"
	CONFIG=$tmp/config
	[[ $(module_sig_hash) == sha384 ]]
	printf 'no hash here\n' >"$tmp/config"
	[[ $(module_sig_hash) == sha512 ]]

	mkdir -p "$tmp/mods"
	MODDIR=$tmp/mods
	printf 'unsigned\n' >"$MODDIR/vboxdrv.ko"
	# Missing optional modules (vboxpci) must not trip set -e.
	[[ $(present_modules) == "$MODDIR/vboxdrv.ko" ]]
	found=$(present_modules)
	[[ $found == "$MODDIR/vboxdrv.ko" ]]

	# Fake modinfo: signer line only when the file contains SIGNED.
	mkdir -p "$tmp/bin"
	cat >"$tmp/bin/modinfo" <<'EOF'
#!/bin/sh
file=
for a in "$@"; do file=$a; done
if grep -q SIGNED "$file" 2>/dev/null; then
	echo 'Test Module key'
fi
EOF
	chmod +x "$tmp/bin/modinfo"
	PATH="$tmp/bin:$PATH"
	needs_sign "$MODDIR/vboxdrv.ko"
	printf 'SIGNED\n' >"$MODDIR/vboxdrv.ko"
	needs_sign "$MODDIR/vboxdrv.ko" && exit 1
	[[ $(module_signer "$MODDIR/vboxdrv.ko") == 'Test Module key' ]]

	# A finished sign loop must return 0; a trailing `needs_sign && exit`
	# leaves status 1 and `set -e` skips load_modules.
	sign_modules

	module_loaded "no-such-vbox-module-$$" && exit 1
	# When vboxdrv is live, the loaded probe must succeed under pipefail.
	if [[ -d /sys/module/vboxdrv ]]; then
		module_loaded vboxdrv
	fi
	echo "self-check ok"
}

cmd=${1:-sign}
case $cmd in
-h | --help | help)
	usage
	exit 0
	;;
self-check)
	self_check
	exit 0
	;;
sign | '')
	;;
*)
	usage >&2
	exit 1
	;;
esac

if [[ $# -gt 1 ]]; then
	usage >&2
	exit 1
fi

if [[ $(id -u) -ne 0 ]]; then
	exec sudo "$0" "$@"
fi

require_tools
ensure_mok
ensure_modules
sign_modules
load_modules
echo "VirtualBox modules loaded for $KERN_VER"
