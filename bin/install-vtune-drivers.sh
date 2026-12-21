#!/usr/bin/env bash
# Build, sign, and load Intel VTune sampling drivers for the running kernel.
# dpkg-reconfigure uses the default gcc, which can be older than the compiler
# that built a mainline kernel. Modules also need the Ubuntu module MOK.
set -euo pipefail

MOK_PRIV=${MOK_PRIV:-/var/lib/shim-signed/mok/MOK.priv}
MOK_DER=${MOK_DER:-/var/lib/shim-signed/mok/MOK.der}
KERN_VER=${KERN_VER:-$(uname -r)}
CONFIG=${CONFIG:-/boot/config-$KERN_VER}
VTUNE_SRC=${VTUNE_SRC:-/opt/intel/oneapi/vtune/latest/sepdk/src}
LOAD_SCRIPT=${LOAD_SCRIPT:-/usr/local/sbin/sep5-load.sh}
REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
PATCH_DIR=${PATCH_DIR:-$REPO_ROOT/patches/vtune}
KERNEL_BUILD=${KERNEL_BUILD:-/lib/modules/$KERN_VER/build}

usage() {
	cat <<EOF
Usage: install-vtune-drivers.sh

Build VTune sepdk drivers for $KERN_VER with the compiler named in
$CONFIG, sign them with $MOK_DER, and load them.

dpkg-reconfigure intel-oneapi-vtune builds with gcc. A mainline kernel
built by gcc-16 then fails on flags such as -fdiagnostics-show-context=2.
Unsigned modules are rejected while module.sig_enforce is Y. On kernels
whose headers dropped rdmsr_safe_on_cpu and the named irq_cpustat_t
fields, the script patches SoC Watch before the build. If that driver
still fails, the incomplete socwatch/drivers directory is removed so
sep5 can load.

Re-run after a kernel change or a VTune package upgrade.
See README.md, "VTune drivers and Secure Boot".
EOF
}

compiler_from_cc_text() {
	local text=$1
	if [[ $text =~ gcc-([0-9]+) ]]; then
		printf 'gcc-%s\n' "${BASH_REMATCH[1]}"
	elif [[ $text =~ clang ]]; then
		printf 'clang\n'
	else
		printf 'gcc\n'
	fi
}

kernel_compiler() {
	local text cc
	text=$(sed -n 's/^CONFIG_CC_VERSION_TEXT="\(.*\)"/\1/p' "$CONFIG" 2>/dev/null || true)
	cc=$(compiler_from_cc_text "$text")
	command -v "$cc" >/dev/null 2>&1 || {
		echo "Kernel $KERN_VER was built with ${text:-unknown}; $cc is not installed" >&2
		exit 1
	}
	printf '%s\n' "$cc"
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
	find "$VTUNE_SRC" -name '*.ko' -print | sort
}

require_tools() {
	local cmd
	for cmd in kmodsign modinfo mokutil openssl find patch; do
		command -v "$cmd" >/dev/null 2>&1 || {
			echo "missing $cmd" >&2
			exit 1
		}
	done
	[[ -x $VTUNE_SRC/build-driver && -x $VTUNE_SRC/boot-script ]] || {
		echo "VTune sepdk not found at $VTUNE_SRC" >&2
		exit 1
	}
	[[ -f $CONFIG ]] || {
		echo "Missing kernel config $CONFIG" >&2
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

sep5_module() {
	local name
	name=$("$VTUNE_SRC/build-driver" --print-driver-name)
	printf '%s\n' "$VTUNE_SRC/$name"
}

kernel_header() {
	printf '%s\n' "$KERNEL_BUILD/$1"
}

# 7.3 and 7.4 headers on this host already use the q MSR helpers and
# irq_cpustat_t.counts[]. Detect that from the headers, not uname.
socwatch_needs_msr_patch() {
	local src=$VTUNE_SRC/socwatch/socwatch_driver/src/sw_ops_provider.c
	local hdr
	hdr=$(kernel_header arch/x86/include/asm/msr.h)
	[[ -f $src && -f $hdr ]] || return 1
	grep -q 'if (rdmsr_safe_on_cpu(' "$src" || return 1
	grep -q 'rdmsrq_safe_on_cpu' "$hdr"
}

socwatch_needs_irq_patch() {
	local src=$VTUNE_SRC/socwatch/socwatch_driver/src/sw_trace_notifier_provider.c
	local hdr
	hdr=$(kernel_header arch/x86/include/asm/hardirq.h)
	[[ -f $src && -f $hdr ]] || return 1
	grep -q 'stats->__nmi_count' "$src" || return 1
	grep -q 'counts\[IRQ_COUNT_MAX\]' "$hdr"
}

apply_socwatch_patch() {
	local patchfile=$1
	local dir=$VTUNE_SRC/socwatch/socwatch_driver/src
	[[ -f $patchfile ]] || {
		echo "Missing $patchfile" >&2
		exit 1
	}
	patch -d "$dir" -p1 --forward --batch <"$patchfile"
}

patch_socwatch_for_kernel() {
	if socwatch_needs_msr_patch; then
		echo "Patching SoC Watch MSR helpers for $KERN_VER"
		apply_socwatch_patch "$PATCH_DIR/socwatch-msr-on-cpu.patch"
	fi
	if socwatch_needs_irq_patch; then
		echo "Patching SoC Watch irq_cpustat_t access for $KERN_VER"
		apply_socwatch_patch "$PATCH_DIR/socwatch-irq-cpustat.patch"
	fi
}

# SoC Watch copies load scripts into drivers/ even when the .ko failed to
# build. insmod-sep then treats that directory as a driver that must load.
drop_incomplete_socwatch() {
	local dir=$VTUNE_SRC/socwatch/drivers
	[[ -d $dir ]] || return 0
	compgen -G "$dir/*.ko" >/dev/null && return 0
	echo "SoC Watch did not build for $KERN_VER; skipping the power driver"
	rm -rf "$dir"
}

build_drivers() {
	local cc=$1
	echo "Building VTune drivers for $KERN_VER with $cc"
	patch_socwatch_for_kernel
	(
		cd "$VTUNE_SRC"
		./build-driver --c-compiler="$cc" --non-interactive
	)
	drop_incomplete_socwatch
	[[ -f $(sep5_module) ]] || {
		echo "sep5 module missing after build: $(sep5_module)" >&2
		exit 1
	}
}

sign_modules() {
	local hash path found=0
	hash=$(module_sig_hash)
	while IFS= read -r path; do
		[[ -n $path ]] || continue
		found=1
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
	[[ $found -eq 1 ]] || {
		echo "No VTune .ko files under $VTUNE_SRC" >&2
		exit 1
	}
}

patch_load_script() {
	local cc=$1
	[[ -f $LOAD_SCRIPT ]] || return 0
	grep -q '^BUILD_OPTIONS=' "$LOAD_SCRIPT" || {
		echo "No BUILD_OPTIONS line in $LOAD_SCRIPT" >&2
		exit 1
	}
	sed -i "s|^BUILD_OPTIONS=.*|BUILD_OPTIONS=\" -ni --c-compiler=${cc}\"|" "$LOAD_SCRIPT"
}

module_loaded() {
	[[ -d /sys/module/$1 ]]
}

load_drivers() {
	(
		cd "$VTUNE_SRC"
		./boot-script --install
	)
	patch_load_script "$1"
	systemctl restart sep5.service
	module_loaded sep5 || {
		echo "sep5 did not load. Check: journalctl -k -b | grep -iE 'sep5|unsigned'" >&2
		exit 1
	}
}

add_vtune_user() {
	local user=${SUDO_USER:-}
	[[ -n $user && $user != root ]] || return 0
	getent group vtune >/dev/null || return 0
	if id -nG "$user" | grep -qw vtune; then
		return 0
	fi
	usermod -aG vtune "$user"
	echo "Added $user to group vtune; log out and back in before running VTune"
}

self_check() {
	local tmp
	tmp=$(mktemp -d)
	trap 'rm -rf "$tmp"' RETURN

	[[ $(compiler_from_cc_text 'x86_64-linux-gnu-gcc-16 (Ubuntu 16.2.0-8ubuntu1) 16.2.0') == gcc-16 ]]
	[[ $(compiler_from_cc_text 'gcc (Ubuntu 15.3.0-4ubuntu1) 15.3.0') == gcc ]]
	[[ $(compiler_from_cc_text 'clang version 19.1.0') == clang ]]

	printf 'CONFIG_MODULE_SIG_HASH="sha384"\n' >"$tmp/config"
	CONFIG=$tmp/config
	[[ $(module_sig_hash) == sha384 ]]
	printf 'no hash here\n' >"$tmp/config"
	[[ $(module_sig_hash) == sha512 ]]

	mkdir -p "$tmp/src/socwatch/drivers" "$tmp/bin"
	VTUNE_SRC=$tmp/src
	printf '#!/bin/sh\necho sep5-test.ko\n' >"$VTUNE_SRC/build-driver"
	chmod +x "$VTUNE_SRC/build-driver"
	printf 'load\n' >"$VTUNE_SRC/socwatch/drivers/insmod-socwatch"
	drop_incomplete_socwatch
	[[ ! -d $VTUNE_SRC/socwatch/drivers ]]
	mkdir -p "$VTUNE_SRC/socwatch/drivers"
	printf 'ko\n' >"$VTUNE_SRC/socwatch/drivers/socwatch.ko"
	drop_incomplete_socwatch
	[[ -f $VTUNE_SRC/socwatch/drivers/socwatch.ko ]]
	rm -rf "$VTUNE_SRC/socwatch"

	printf 'unsigned\n' >"$VTUNE_SRC/sep5-test.ko"
	[[ $(present_modules) == "$VTUNE_SRC/sep5-test.ko" ]]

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
	needs_sign "$VTUNE_SRC/sep5-test.ko"
	printf 'SIGNED\n' >"$VTUNE_SRC/sep5-test.ko"
	needs_sign "$VTUNE_SRC/sep5-test.ko" && exit 1
	[[ $(module_signer "$VTUNE_SRC/sep5-test.ko") == 'Test Module key' ]]

	LOAD_SCRIPT=$tmp/sep5-load.sh
	printf 'BUILD_OPTIONS=" -ni"\n' >"$LOAD_SCRIPT"
	patch_load_script gcc-16
	grep -qx 'BUILD_OPTIONS=" -ni --c-compiler=gcc-16"' "$LOAD_SCRIPT"

	# Header probes and patch apply, using the installed VTune sources
	# when they are present.
	if [[ -f /opt/intel/oneapi/vtune/latest/sepdk/src/socwatch/socwatch_driver/src/sw_ops_provider.c ]]; then
		mkdir -p "$tmp/vtune/socwatch/socwatch_driver/src" "$tmp/kbuild/arch/x86/include/asm"
		VTUNE_SRC=$tmp/vtune
		KERNEL_BUILD=$tmp/kbuild
		PATCH_DIR=$REPO_ROOT/patches/vtune
		cp /opt/intel/oneapi/vtune/latest/sepdk/src/socwatch/socwatch_driver/src/sw_ops_provider.c \
			"$VTUNE_SRC/socwatch/socwatch_driver/src/"
		cp /opt/intel/oneapi/vtune/latest/sepdk/src/socwatch/socwatch_driver/src/sw_trace_notifier_provider.c \
			"$VTUNE_SRC/socwatch/socwatch_driver/src/"
		printf 'int rdmsrq_safe_on_cpu(unsigned int cpu, u32 msr_no, u64 *q);\n' \
			>"$KERNEL_BUILD/arch/x86/include/asm/msr.h"
		printf 'unsigned int counts[IRQ_COUNT_MAX];\n' \
			>"$KERNEL_BUILD/arch/x86/include/asm/hardirq.h"
		socwatch_needs_msr_patch
		socwatch_needs_irq_patch
		patch_socwatch_for_kernel
		grep -q 'sw_rdmsr_safe_on_cpu(' "$VTUNE_SRC/socwatch/socwatch_driver/src/sw_ops_provider.c"
		grep -q 'stats->counts\[IRQ_COUNT_NMI\]' \
			"$VTUNE_SRC/socwatch/socwatch_driver/src/sw_trace_notifier_provider.c"
		socwatch_needs_msr_patch && exit 1
		socwatch_needs_irq_patch && exit 1
		patch_socwatch_for_kernel
	fi

	module_loaded "no-such-vtune-module-$$" && exit 1
	if [[ -d /sys/module/sep5 ]]; then
		module_loaded sep5
	fi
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
install | '')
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
CC=$(kernel_compiler)
build_drivers "$CC"
sign_modules
load_drivers "$CC"
add_vtune_user
echo "VTune drivers loaded for $KERN_VER with $CC"
