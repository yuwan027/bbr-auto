#!/bin/bash
# Install sysctl.conf as /etc/sysctl.d/99-tuning.conf and apply it.
# Other sysctl files are left alone.
set -euo pipefail
cd "$(dirname "$0")"

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }

CONF=/etc/sysctl.d/99-tuning.conf
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT

cat sysctl.conf > "$TMP"

# tcp_mem, in pages. The maximum is 1/8 of RAM but at least 1 GiB,
# and never more than 1/4 of RAM.
awk -v page="$(getconf PAGESIZE)" '/^MemTotal:/ {
	ram = $2 * 1024 / page; gib = 1073741824 / page
	max = ram / 8
	if (max < gib) max = gib
	if (max > ram / 4) max = ram / 4
	printf "\nnet.ipv4.tcp_mem = %d %d %d\n", max / 2, max * 3 / 4, max
}' /proc/meminfo >> "$TMP"

# Keep bbr_auto as the default if install.sh has set it up.
if modinfo tcp_bbr_auto >/dev/null 2>&1; then
	modprobe tcp_bbr_auto
	sed -i 's/^\(net.ipv4.tcp_congestion_control = \).*/\1bbr_auto/' "$TMP"
else
	modprobe tcp_bbr || true
fi

install -d /etc/sysctl.d
install -m 644 "$TMP" "$CONF"
sysctl -e -p "$CONF"

# Point out other files that set the same keys.
keys=$(sed -n 's/^\([a-z][^ =]*\) *=.*/\1/p' "$CONF" | sed 's/\./[.\/]/g' | paste -sd'|')
files=()
for f in /etc/sysctl.d/*.conf /etc/sysctl.conf; do
	case $f in "$CONF" | */zz-bbr-auto.conf) continue ;; esac
	[ -f "$f" ] && files+=("$f")
done
if [ "${#files[@]}" -gt 0 ] && grep -HnE "^[[:space:]]*-?($keys)[[:space:]]*=" "${files[@]}"; then
	echo "The lines above set the same keys and may override $CONF." >&2
fi
