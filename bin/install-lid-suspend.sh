#!/usr/bin/env bash
# Install lid-close -> suspend (logind ignore + udev rule). COSMIC / multi-monitor safe.
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)

if [ "$(id -u)" -ne 0 ]; then
	exec sudo "$0" "$@"
fi

install -d /etc/systemd/logind.conf.d /etc/udev/rules.d
install -m644 "$REPO_ROOT/etc/systemd/logind.conf.d/50-lid-suspend.conf" \
	/etc/systemd/logind.conf.d/50-lid-suspend.conf
install -m644 "$REPO_ROOT/etc/udev/rules.d/71-lid-suspend.rules" \
	/etc/udev/rules.d/71-lid-suspend.rules
udevadm control --reload-rules
systemctl restart systemd-logind

echo "Installed lid suspend policy."
echo "  /etc/systemd/logind.conf.d/50-lid-suspend.conf"
echo "  /etc/udev/rules.d/71-lid-suspend.rules"
busctl get-property org.freedesktop.login1 /org/freedesktop/login1 \
	org.freedesktop.login1.Manager HandleLidSwitch HandleLidSwitchDocked 2>/dev/null || true