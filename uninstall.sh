#!/bin/bash
# Switch new connections back to bbr and remove the module.
set -euo pipefail

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }

NAME=tcp_bbr_auto

if [ -f /etc/systemd/system/bbr-auto.service ]; then
	systemctl disable bbr-auto.service
	rm -f /etc/systemd/system/bbr-auto.service
	systemctl daemon-reload
fi
rm -f "/etc/modules-load.d/$NAME.conf" /etc/sysctl.d/zz-bbr-auto.conf
modprobe tcp_bbr
sysctl -w net.ipv4.tcp_congestion_control=bbr
for v in $(dkms status "$NAME" | sed -n "s|^$NAME[/, ]*\\([0-9.]*\\).*|\\1|p" | sort -u); do
	dkms remove "$NAME/$v" --all
	rm -rf "/usr/src/$NAME-$v"
done
if [ -d "/sys/module/$NAME" ]; then
	rmmod "$NAME" || echo "still used by open connections; it goes away on reboot"
fi
