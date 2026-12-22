#!/bin/bash
# Switch new connections back to bbr and remove the module.
set -euo pipefail
cd "$(dirname "$0")"

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }

NAME=tcp_bbr_auto
VER=$(. ./dkms.conf && echo "$PACKAGE_VERSION")

rm -f "/etc/modules-load.d/$NAME.conf" /etc/sysctl.d/zz-bbr-auto.conf
if [ -f /etc/sysctl.d/99-tuning.conf ]; then
	sed -i 's/= bbr_auto$/= bbr/' /etc/sysctl.d/99-tuning.conf
fi
modprobe tcp_bbr
sysctl -w net.ipv4.tcp_congestion_control=bbr
if [ -n "$(dkms status "$NAME/$VER")" ]; then
	dkms remove "$NAME/$VER" --all
fi
rm -rf "/usr/src/$NAME-$VER"
rmmod "$NAME" || echo "still used by open connections; it goes away on reboot"
