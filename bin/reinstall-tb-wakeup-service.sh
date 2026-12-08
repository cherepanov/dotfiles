#!/usr/bin/env bash
# Move tb-wakeup-off.service from ~/tb-wakeup-off.sh to ~/dotfiles/bin/tb-wakeup-off.sh
set -euo pipefail

DOTFILES_SCRIPT=$(readlink -f "$(dirname "$0")/tb-wakeup-off.sh")
OLD_HOME_SCRIPT=/home/ac/tb-wakeup-off.sh

if [ "$(id -u)" -ne 0 ]; then
	exec sudo "$0" "$@"
fi

if systemctl cat tb-wakeup-off.service &>/dev/null; then
	if [ -x "$OLD_HOME_SCRIPT" ]; then
		"$OLD_HOME_SCRIPT" uninstall
	else
		"$DOTFILES_SCRIPT" uninstall
	fi
fi

if [ -e "$OLD_HOME_SCRIPT" ]; then
	rm -f "$OLD_HOME_SCRIPT"
	echo "Removed $OLD_HOME_SCRIPT"
fi

"$DOTFILES_SCRIPT" permanent
echo "Service points at:"
grep '^Exec' /etc/systemd/system/tb-wakeup-off.service