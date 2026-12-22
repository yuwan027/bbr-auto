#!/bin/bash
# Replace the system's sysctl configuration with sysctl.conf from this repository.
# Clears /etc/sysctl.d and /etc/sysctl.conf first.
set -euo pipefail
cd "$(dirname "$0")"

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }

CONF=/etc/sysctl.d/99-tuning.conf

install -d /etc/sysctl.d
rm -rf /etc/sysctl.d/*
install -m 644 sysctl.conf "$CONF"

# tcp_mem, in 4 KiB pages: 1/16, 3/32 and 1/8 of RAM.
awk '/MemTotal/ { p = $2 / 4; printf "net.ipv4.tcp_mem = %d %d %d\n", p / 16, p * 3 / 32, p / 8 }' \
	/proc/meminfo >> "$CONF"

# Keep bbr_auto as the default if install.sh has set it up.
if modinfo tcp_bbr_auto >/dev/null 2>&1; then
	modprobe tcp_bbr_auto
	sed -i 's/^\(net.ipv4.tcp_congestion_control = \).*/\1bbr_auto/' "$CONF"
fi

: > /etc/sysctl.conf
sysctl --system
