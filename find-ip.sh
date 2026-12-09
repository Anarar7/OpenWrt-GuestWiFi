#!/bin/sh
# Best-effort guest DHCP + neighbor matching; verify on the target OpenWrt unit.
# Never infer IP from MAC unless station is currently associated on Guest.
MAC=$(printf '%s' "$1" | tr 'A-F' 'a-f')
printf '%s\n' "$MAC" | grep -Eq '^([0-9a-f]{2}:){5}[0-9a-f]{2}$' || exit 1
iw dev phy0-ap1 station dump 2>/dev/null | grep -qi "^Station $MAC " || exit 1
NOW=$(date +%s)
if [ -r /tmp/dhcp.leases ]; then
    IP=$(awk -v m="$MAC" -v now="$NOW" '$2==m && $1>now && $3 ~ /^192\.168\.20\./ {print $3; exit}' /tmp/dhcp.leases)
    case "$IP" in 192.168.20.*) printf '%s\n' "$IP"; exit 0;; esac
fi
# Neighbor table can give an address when DHCP lease file is not yet updated.
IP=$(ip -4 neigh show dev phy0-ap1 2>/dev/null | awk -v m="$MAC" 'tolower($3)==m && $1 ~ /^192\.168\.20\./ && $NF !~ /FAILED|INCOMPLETE/ {print $1; exit}')
case "$IP" in 192.168.20.*) printf '%s\n' "$IP"; exit 0;; esac
exit 1
