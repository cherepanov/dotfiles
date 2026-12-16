#!/usr/bin/env bash
# Install the Secure Boot kernel-signing hook, or sign kernels already in /boot.
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
HOOK_SRC="$REPO_ROOT/etc/kernel/postinst.d/zz-sign-mok"
HOOK_DST=/etc/kernel/postinst.d/zz-sign-mok
# Not MOK.der: that cert has the module-signing EKU, and shim will not
# use it to verify a kernel. This pair is created on first run.
MOK_PRIV=${MOK_PRIV:-/var/lib/shim-signed/mok/kernel.priv}
MOK_DER=${MOK_DER:-/var/lib/shim-signed/mok/kernel.der}
KERNEL_CN='wh2 Secure Boot Kernel key'

usage() {
	cat <<EOF
Usage: install-kernel-mok-sign.sh [install|sign]

  install    copy the postinst hook to $HOOK_DST
             and queue MOK enrollment if the local key is not enrolled
  sign       one-shot: sign unsigned /boot/vmlinuz-* already installed,
             point GRUB_DEFAULT at the newest one when that is the newest
             installed kernel, then update-grub

The hook signs each new unsigned kernel at install time. Ubuntu kernels that
already have a signature are skipped. Shim shows the blue MokManager screen
only when an import is queued. If that screen does not appear, run sign
again. See README.md, "Secure Boot signing for unsigned kernels".
EOF
}

require_tools() {
	local cmd
	for cmd in sbsign sbverify openssl mokutil; do
		command -v "$cmd" >/dev/null 2>&1 || {
			echo "missing $cmd (package sbsigntool or mokutil)" >&2
			exit 1
		}
	done
}

ensure_kernel_key() {
	if [[ -f $MOK_PRIV && -f $MOK_DER ]]; then
		if openssl x509 -in "$MOK_DER" -inform DER -noout -text \
			| grep -q '1.3.6.1.4.1.2312.16.1.2'; then
			echo "Refusing $MOK_DER: shim ignores a cert with the module-signing EKU." >&2
			exit 1
		fi
		return 0
	fi
	if [[ -f $MOK_PRIV || -f $MOK_DER ]]; then
		echo "Missing one of $MOK_PRIV and $MOK_DER" >&2
		exit 1
	fi
	echo "Creating $MOK_DER (code signing only; not the module MOK)."
	install -d -m 755 /var/lib/shim-signed/mok
	openssl req -new -x509 -newkey rsa:2048 \
		-keyout "$MOK_PRIV" -outform DER -out "$MOK_DER" \
		-nodes -days 36500 \
		-subj "/CN=${KERNEL_CN}/" \
		-addext "extendedKeyUsage=codeSigning"
	chmod 600 "$MOK_PRIV"
	chmod 644 "$MOK_DER"
}

# mokutil --test-key exits 0 for every answer and prints the state.
# "already in the enrollment request" is pending, not a failure.
mok_enroll_state() {
	local status=$1
	if [[ $status == *"already in the enrollment request"* ]]; then
		echo pending
	elif [[ $status == *"is already enrolled"* ]]; then
		echo enrolled
	elif [[ $status == *"is not enrolled"* ]]; then
		echo absent
	else
		echo unknown
	fi
}

ensure_mok_enrolled() {
	local status state
	status=$(mokutil --test-key "$MOK_DER" 2>&1 || true)
	state=$(mok_enroll_state "$status")
	case $state in
	enrolled)
		echo "MOK already enrolled"
		return 0
		;;
	pending)
		echo "MOK import is pending. Confirm it on the MokManager screen at the next reboot."
		return 0
		;;
	absent)
		if mokutil --list-new 2>&1 | grep -q "$KERNEL_CN"; then
			echo "MOK import is pending. Confirm it on the MokManager screen at the next reboot."
			return 0
		fi
		echo "Importing MOK. Set a one-time password, then confirm it on the blue screen at the next reboot."
		mokutil --import "$MOK_DER"
		;;
	*)
		echo "mokutil --test-key failed:" >&2
		printf '%s\n' "$status" >&2
		exit 1
		;;
	esac
}

set_grub_default() {
	local grub=$1 version=$2
	local title="Advanced options for Ubuntu>Ubuntu, with Linux $version"
	[[ -f $grub ]] || return 0
	if grep -q '^GRUB_DEFAULT=' "$grub"; then
		sed -i "s|^GRUB_DEFAULT=.*|GRUB_DEFAULT=\"$title\"|" "$grub"
	else
		printf 'GRUB_DEFAULT="%s"\n' "$title" >>"$grub"
	fi
}

# Sign every unsigned vmlinuz in $1. Write GRUB_DEFAULT in $2 only when the
# newest image we sign is also the newest image installed.
# Sets SIGNED_ANY=1 and DEFAULT_CHANGED=1 for the caller.
sign_installed() {
	local boot=$1 grub=$2 hook=$3
	local -a images=()
	local image version newest_installed="" newest_signed="" before after
	SIGNED_ANY=0
	DEFAULT_CHANGED=0
	shopt -s nullglob
	images=("$boot"/vmlinuz-*)
	shopt -u nullglob
	((${#images[@]})) || {
		echo "No kernels in $boot"
		return 0
	}
	mapfile -t images < <(printf '%s\n' "${images[@]}" | sort -V)
	newest_installed=$(basename "${images[-1]}")
	newest_installed=${newest_installed#vmlinuz-}
	for image in "${images[@]}"; do
		[[ $image == *.moksigned ]] && continue
		[[ -f $image ]] || continue
		version=$(basename "$image")
		version=${version#vmlinuz-}
		before=$(sha256sum "$image")
		MOK_SIGN_SET_DEFAULT=0 "$hook" "$version" "$image"
		after=$(sha256sum "$image")
		if [[ $before == "$after" ]]; then
			continue
		fi
		newest_signed=$version
		SIGNED_ANY=1
		echo "Signed $image"
	done
	if [[ -z $newest_signed ]]; then
		echo "No unsigned kernels in $boot"
		return 0
	fi
	if [[ $newest_signed == "$newest_installed" ]]; then
		set_grub_default "$grub" "$newest_signed"
		DEFAULT_CHANGED=1
		echo "GRUB_DEFAULT -> $newest_signed"
		return 0
	fi
	echo "Left GRUB_DEFAULT unchanged; newest installed kernel is $newest_installed"
}

self_check() {
	local tmp fake boot grub hook image
	[[ $(mok_enroll_state "/var/lib/shim-signed/mok/MOK.der is already in the enrollment request") == pending ]]
	[[ $(mok_enroll_state "/var/lib/shim-signed/mok/MOK.der is already enrolled") == enrolled ]]
	[[ $(mok_enroll_state "/var/lib/shim-signed/mok/MOK.der is not enrolled") == absent ]]
	[[ $(mok_enroll_state "mokutil: something else") == unknown ]]
	tmp=$(mktemp -d)
	trap 'rm -rf "$tmp"' RETURN
	fake=$tmp/bin
	boot=$tmp/boot
	grub=$tmp/grub
	mkdir -p "$fake" "$boot"
	hook=$HOOK_SRC

	cat >"$fake/sbverify" <<'EOF'
#!/bin/sh
file=
for a in "$@"; do file=$a; done
if grep -q Canonical "$file" 2>/dev/null; then
	printf '%s\n' 'signature 1' ' - /CN=Canonical Ltd. Master Certificate Authority'
	exit 0
fi
if grep -q SIGNED "$file" 2>/dev/null; then
	echo "signature 1"
fi
exit 0
EOF
	cat >"$fake/sbsign" <<'EOF'
#!/bin/sh
out= prev=
for a in "$@"; do
	if [ "$prev" = --output ]; then out=$a; fi
	prev=$a
done
printf 'SIGNED\n' >"$out"
EOF
	cat >"$fake/openssl" <<'EOF'
#!/bin/sh
out= prev=
for a in "$@"; do
	if [ "$prev" = -out ]; then out=$a; fi
	prev=$a
done
printf 'PEM\n' >"$out"
EOF
	chmod +x "$fake/sbverify" "$fake/sbsign" "$fake/openssl"

	printf 'RAW\n' >"$boot/vmlinuz-1.0.0-unsigned"
	printf 'Canonical\n' >"$boot/vmlinuz-2.0.0-already"
	printf 'GRUB_DEFAULT="old"\n' >"$grub"
	export PATH="$fake:$PATH" MOK_PRIV=$tmp/MOK.priv MOK_DER=$tmp/MOK.der
	printf 'priv\n' >"$MOK_PRIV"
	printf 'der\n' >"$MOK_DER"

	MOK_SIGN_SET_DEFAULT=1 GRUB_DEFAULT_FILE=$grub "$hook" 2.0.0-already "$boot/vmlinuz-2.0.0-already"
	grep -qx 'GRUB_DEFAULT="old"' "$grub"
	grep -qx Canonical "$boot/vmlinuz-2.0.0-already"

	MOK_SIGN_SET_DEFAULT=1 GRUB_DEFAULT_FILE=$grub "$hook" 1.0.0-unsigned "$boot/vmlinuz-1.0.0-unsigned"
	grep -qx SIGNED "$boot/vmlinuz-1.0.0-unsigned"
	grep -qx 'GRUB_DEFAULT="Advanced options for Ubuntu>Ubuntu, with Linux 1.0.0-unsigned"' "$grub"

	# Newest image is already signed: sign the older one, do not move the default backward.
	printf 'GRUB_DEFAULT="keep"\n' >"$grub"
	printf 'RAW\n' >"$boot/vmlinuz-1.0.0-unsigned"
	sign_installed "$boot" "$grub" "$hook"
	[[ $SIGNED_ANY == 1 && $DEFAULT_CHANGED == 0 ]]
	grep -qx 'GRUB_DEFAULT="keep"' "$grub"
	grep -qx SIGNED "$boot/vmlinuz-1.0.0-unsigned"

	# Newest image is unsigned: sign it and point the default at it.
	printf 'RAW\n' >"$boot/vmlinuz-3.0.0-new"
	printf 'GRUB_DEFAULT="keep"\n' >"$grub"
	sign_installed "$boot" "$grub" "$hook"
	[[ $SIGNED_ANY == 1 && $DEFAULT_CHANGED == 1 ]]
	grep -qx 'GRUB_DEFAULT="Advanced options for Ubuntu>Ubuntu, with Linux 3.0.0-new"' "$grub"
	grep -qx SIGNED "$boot/vmlinuz-3.0.0-new"

	echo "self-check ok"
}

cmd=${1:-install}
case $cmd in
-h | --help | help)
	usage
	exit 0
	;;
self-check)
	self_check
	exit 0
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
ensure_kernel_key

case $cmd in
install)
	install -d /etc/kernel/postinst.d
	install -m755 "$HOOK_SRC" "$HOOK_DST"
	echo "Installed $HOOK_DST"
	ensure_mok_enrolled
	echo "Already-installed kernels are not signed yet. Run: sudo $0 sign"
	;;
sign)
	ensure_mok_enrolled
	sign_installed /boot /etc/default/grub "$HOOK_SRC"
	if [[ $DEFAULT_CHANGED == 1 ]]; then
		update-grub
	fi
	;;
*)
	usage >&2
	exit 1
	;;
esac
