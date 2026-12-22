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
# and never more than 1/4 of RAM. New connections slow to a crawl above the
# first value, so it sits close to the maximum.
awk -v page="$(getconf PAGESIZE)" '/^MemTotal:/ {
	ram = $2 * 1024 / page; gib = 1073741824 / page
	max = ram / 8
	if (max < gib) max = gib
	if (max > ram / 4) max = ram / 4
	printf "\nnet.ipv4.tcp_mem = %d %d %d\n", max * 2 / 3, max * 5 / 6, max
}' /proc/meminfo >> "$TMP"

modprobe tcp_bbr || true

install -d /etc/sysctl.d
install -m 644 "$TMP" "$CONF"
sysctl -e -p "$CONF" || echo "Some keys could not be set here." >&2
# install.sh sets this up; it puts bbr_auto back as the default.
if systemctl is-enabled --quiet bbr-auto.service 2>/dev/null; then
	systemctl restart bbr-auto.service || echo "bbr_auto did not load, using bbr." >&2
fi

# Point out files that are read later and set the same keys.
keys=$(sed -n 's/^\([a-z][^ =]*\) *=.*/\1/p' "$CONF" | sed 's/\./[.\/]/g' | paste -sd'|')
files=()
for f in /etc/sysctl.d/*.conf /etc/sysctl.conf; do
	case $f in "$CONF" | */zz-bbr-auto.conf) continue ;; esac
	[ "$f" = /etc/sysctl.conf ] || LC_ALL=C expr "$f" ">" "$CONF" >/dev/null || continue
	[ -f "$f" ] && files+=("$f")
done
if [ "${#files[@]}" -gt 0 ] && grep -HnE "^[[:space:]]*-?($keys)[[:space:]]*=" "${files[@]}"; then
	echo "The lines above set the same keys and override $CONF at boot." >&2
fi
