#!/bin/bash
# Build tcp_bbr_auto with DKMS and make it the default now and on every boot.
# The sysctl default stays bbr, so a boot without the module falls back to bbr.
set -euo pipefail
cd "$(dirname "$0")"

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }

NAME=tcp_bbr_auto
VER=$(. ./dkms.conf && echo "$PACKAGE_VERSION")
KDIR=/lib/modules/$(uname -r)/build

if ! command -v dkms >/dev/null || [ ! -e "$KDIR" ]; then
	apt-get update
	apt-get install -y dkms gcc make "linux-headers-$(uname -r)"
fi
# Without the headers metapackage, DKMS cannot build for the next kernel.
for p in "linux-headers-$(dpkg --print-architecture)" linux-headers-generic; do
	if apt-cache show "$p" >/dev/null 2>&1; then
		apt-get install -y "$p"
		break
	fi
done

# Compile once before touching an installed version.
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cp tcp_bbr_auto.c Kbuild "$TMP/"
make -C "$KDIR" M="$TMP" modules

for v in $(dkms status "$NAME" | sed -n "s|^$NAME[/, ]*\\([0-9.]*\\).*|\\1|p" | sort -u); do
	dkms remove "$NAME/$v" --all
	rm -rf "/usr/src/$NAME-$v"
done
install -d "/usr/src/$NAME-$VER"
install -m 644 tcp_bbr_auto.c Kbuild dkms.conf "/usr/src/$NAME-$VER/"
dkms install "$NAME/$VER"

install -d /etc/sysctl.d
cat > /etc/sysctl.d/zz-bbr-auto.conf <<'EOT'
# bbr-auto.service switches to bbr_auto once the module is loaded.
net.ipv4.tcp_congestion_control = bbr
EOT
cat > /etc/systemd/system/bbr-auto.service <<'EOT'
[Unit]
Description=Use bbr_auto as the default congestion control
After=systemd-modules-load.service systemd-sysctl.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=modprobe tcp_bbr_auto
ExecStart=sysctl -w net.ipv4.tcp_congestion_control=bbr_auto

[Install]
WantedBy=multi-user.target
EOT
rm -f "/etc/modules-load.d/$NAME.conf"
systemctl daemon-reload
systemctl enable bbr-auto.service
systemctl restart bbr-auto.service

if [ "$(cat /sys/module/$NAME/srcversion)" != "$(modinfo -F srcversion $NAME)" ]; then
	echo "An older $NAME is still loaded. Reboot to use the new one." >&2
fi
