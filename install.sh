#!/bin/bash
# Build tcp_bbr_auto with DKMS, load it now and on boot, and make it the default.
set -euo pipefail
cd "$(dirname "$0")"

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }

NAME=tcp_bbr_auto
VER=$(. ./dkms.conf && echo "$PACKAGE_VERSION")

if ! command -v dkms >/dev/null || [ ! -e "/lib/modules/$(uname -r)/build" ]; then
	apt-get update
	apt-get install -y dkms gcc make "linux-headers-$(uname -r)"
fi

if [ -n "$(dkms status "$NAME/$VER")" ]; then
	dkms remove "$NAME/$VER" --all
fi
install -d "/usr/src/$NAME-$VER"
install -m 644 tcp_bbr_auto.c Kbuild dkms.conf "/usr/src/$NAME-$VER/"
dkms install "$NAME/$VER"

modprobe "$NAME"
install -d /etc/modules-load.d /etc/sysctl.d
echo "$NAME" > "/etc/modules-load.d/$NAME.conf"
echo "net.ipv4.tcp_congestion_control = bbr_auto" > /etc/sysctl.d/zz-bbr-auto.conf
sysctl -p /etc/sysctl.d/zz-bbr-auto.conf
