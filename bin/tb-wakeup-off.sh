#!/usr/bin/env bash
# Disable Intel Thunderbolt / USB-C hotplug wake (e.g. Dell WD22TB4 during suspend).
set -euo pipefail

SCRIPT_PATH=$(readlink -f "${BASH_SOURCE[0]}")
UNIT_NAME=tb-wakeup-off.service
UNIT_PATH=/etc/systemd/system/${UNIT_NAME}
STATE_DIR=/var/lib/tb-wakeup-off

# ACPI names on this platform (Core Ultra TB); skipped if missing.
ACPI_TB_NAMES=(TXHC TDM0 TDM1 TRP0 TRP1 TRP2 TRP3)

usage() {
	cat <<EOF
Usage: $(basename "$SCRIPT_PATH") <command>

  temporal    Disable TB wake until reboot (no systemd install).
  permanent   Install systemd oneshot to apply on every boot.
  uninstall   Remove systemd unit and re-enable TB wake sources.
  status      Show current wakeup settings (no root).

Requires sudo for temporal, permanent, and uninstall.
EOF
}

need_root() {
	if [ "$(id -u)" -ne 0 ]; then
		exec sudo "$SCRIPT_PATH" "$@"
	fi
}

acpi_line_state() {
	local name=$1
	awk -v n="$name" '$1 == n { print $3; exit }' /proc/acpi/wakeup 2>/dev/null || true
}

acpi_set() {
	local name=$1 want=$2 # *enabled or *disabled
	local cur
	cur=$(acpi_line_state "$name") || return 0
	[ -n "$cur" ] || return 0
	if [ "$cur" != "$want" ]; then
		echo "$name" >/proc/acpi/wakeup
	fi
}

list_tb_pci_wakeup_paths() {
	local dev dir
	# Intel TB DMA / Type-C xHCI (00:0d.x)
	for dir in /sys/bus/pci/devices/0000:00:0d.*/power/wakeup; do
		[ -e "$dir" ] && printf '%s\n' "$dir"
	done
	# TB4 bridge when dock enumerates (Goshen Ridge)
	for dir in /sys/bus/pci/devices/0000:50:00.0/power/wakeup; do
		[ -e "$dir" ] && printf '%s\n' "$dir"
	done
	while read -r _ _ dev _; do
		dir="/sys/bus/pci/devices/${dev}/power/wakeup"
		[ -e "$dir" ] && printf '%s\n' "$dir"
	done < <(lspci -Dnn 2>/dev/null | grep -iE 'thunderbolt|8086:7ec[0-3]|8086:0b26' || true)
}

pci_wakeup_get() {
	local f=$1
	cat "$f" 2>/dev/null || echo unknown
}

save_state() {
	mkdir -p "$STATE_DIR"
	: >"$STATE_DIR/acpi.saved"
	for name in "${ACPI_TB_NAMES[@]}"; do
		st=$(acpi_line_state "$name")
		[ -n "$st" ] && printf '%s %s\n' "$name" "$st" >>"$STATE_DIR/acpi.saved"
	done
	: >"$STATE_DIR/pci.saved"
	while IFS= read -r f; do
		[ -n "$f" ] || continue
		printf '%s %s\n' "$f" "$(pci_wakeup_get "$f")" >>"$STATE_DIR/pci.saved"
	done < <(list_tb_pci_wakeup_paths | sort -u)
}

_apply() {
	local f name st
	mkdir -p "$STATE_DIR"
	save_state

	for name in "${ACPI_TB_NAMES[@]}"; do
		acpi_set "$name" '*disabled'
	done

	while IFS= read -r f; do
		[ -n "$f" ] || continue
		if [ "$(pci_wakeup_get "$f")" = enabled ]; then
			echo disabled >"$f"
		fi
	done < <(list_tb_pci_wakeup_paths | sort -u)

	echo "TB wake sources disabled."
}

_restore() {
	local name want f state path val

	if [ -f "$STATE_DIR/acpi.saved" ]; then
		while read -r name state; do
			[ -n "$name" ] || continue
			acpi_set "$name" "$state"
		done <"$STATE_DIR/acpi.saved"
	else
		for name in "${ACPI_TB_NAMES[@]}"; do
			acpi_set "$name" '*enabled'
		done
	fi

	if [ -f "$STATE_DIR/pci.saved" ]; then
		while read -r path val; do
			[ -n "$path" ] || continue
			[ -e "$path" ] || continue
			[ "$val" = enabled ] || [ "$val" = disabled ] || continue
			echo "$val" >"$path"
		done <"$STATE_DIR/pci.saved"
	else
		while IFS= read -r f; do
			[ -n "$f" ] || continue
			echo enabled >"$f"
		done < <(list_tb_pci_wakeup_paths | sort -u)
	fi

	echo "TB wake sources restored."
}

install_unit() {
	cat >"$UNIT_PATH" <<UNIT
[Unit]
Description=Disable Thunderbolt wake on boot
After=multi-user.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=${SCRIPT_PATH} _apply
ExecStop=${SCRIPT_PATH} _restore

[Install]
WantedBy=multi-user.target
UNIT
	systemctl daemon-reload
	systemctl enable --now "$UNIT_NAME"
}

cmd_status() {
	local name f
	echo "ACPI (TB-related):"
	for name in "${ACPI_TB_NAMES[@]}"; do
		st=$(acpi_line_state "$name")
		[ -n "$st" ] && printf '  %-6s %s\n' "$name" "$st"
	done
	echo "PCI sysfs:"
	while IFS= read -r f; do
		[ -n "$f" ] || continue
		printf '  %s: %s\n' "$f" "$(pci_wakeup_get "$f")"
	done < <(list_tb_pci_wakeup_paths | sort -u)
	if systemctl cat "$UNIT_NAME" &>/dev/null; then
		echo "Boot hook: ${UNIT_NAME} is $(systemctl is-enabled "$UNIT_NAME" 2>/dev/null || echo unknown)"
	else
		echo "Boot hook: ${UNIT_NAME} not installed (run 'permanent' to enable on boot)"
	fi
}

cmd_temporal() {
	need_root temporal
	_apply
	echo "Temporary until reboot. Use 'permanent' or 'uninstall' for persistent setup."
}

cmd_permanent() {
	need_root permanent
	install_unit
	echo "Installed ${UNIT_NAME}; TB wake disabled now and on future boots."
}

cmd_uninstall() {
	need_root uninstall
	if systemctl is-active "$UNIT_NAME" &>/dev/null; then
		systemctl stop "$UNIT_NAME" || true
	fi
	if systemctl is-enabled "$UNIT_NAME" &>/dev/null; then
		systemctl disable "$UNIT_NAME" || true
	fi
	rm -f "$UNIT_PATH"
	systemctl daemon-reload
	_restore
	rm -rf "$STATE_DIR"
	echo "Removed ${UNIT_NAME} and restored TB wake defaults."
}

main() {
	case ${1:-} in
	temporal) cmd_temporal ;;
	permanent) cmd_permanent ;;
	uninstall) cmd_uninstall ;;
	status) cmd_status ;;
	_apply)
		[ "$(id -u)" -ne 0 ] && exec sudo "$SCRIPT_PATH" _apply
		_apply
		;;
	_restore)
		[ "$(id -u)" -ne 0 ] && exec sudo "$SCRIPT_PATH" _restore
		_restore
		;;
	-h | --help | help | '') usage ;;
	*)
		echo "Unknown command: $1" >&2
		usage >&2
		exit 1
		;;
	esac
}

main "$@"