#!/usr/bin/env bash
# Install lid-close -> suspend (+ lock via greeter). COSMIC / dock: always suspend.
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)

if [ "$(id -u)" -ne 0 ]; then
	exec sudo "$0" "$@"
fi

install -d /etc/systemd/logind.conf.d
install -m644 "$REPO_ROOT/etc/systemd/logind.conf.d/50-lid-suspend.conf" \
	/etc/systemd/logind.conf.d/50-lid-suspend.conf
# Drop broken udev bypass (no SW_LID change uevents; logind handles the input device).
rm -f /etc/udev/rules.d/71-lid-suspend.rules
udevadm control --reload-rules
systemctl restart systemd-logind

echo "Installed lid suspend policy (logind)."
echo "  /etc/systemd/logind.conf.d/50-lid-suspend.conf"
echo "  removed /etc/udev/rules.d/71-lid-suspend.rules (if present)"
busctl get-property org.freedesktop.login1 /org/freedesktop/login1 \
	org.freedesktop.login1.Manager HandleLidSwitch HandleLidSwitchDocked HandleLidSwitchExternalPower 2>/dev/null || true
