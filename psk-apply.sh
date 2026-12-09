#!/bin/sh

set -e
umask 077

BASE="/srv/guestwifi"
DB="$BASE/database/guestwifi.db"
PSK="/var/run/hostapd-phy0-ap1.psk"
LOCK="/tmp/guestwifi-psk-apply.lock"

MODE="${1:-preview}"

case "$MODE" in
    preview|apply) ;;
    *) exit 1 ;;
esac

if ! mkdir "$LOCK" 2>/dev/null; then
    echo "ERROR: PSK update already running"
    exit 1
fi

trap 'rm -rf "$LOCK"' EXIT
trap 'exit 1' HUP INT TERM

CANDIDATE="$LOCK/candidate.psk"
ORIGINAL="$LOCK/original.psk"

lua - "$BASE" "$DB" "$CANDIDATE" <<'LUA'
local base = arg[1]
local db = arg[2]
local output = arg[3]

local sync = dofile(
    base .. "/backend/psk_sync.lua"
)

local count = sync.render(db, output)

print("Generated PSK count:", count)
LUA

if [ "$MODE" = "preview" ]; then
    echo "Preview mode: no Wi-Fi changes"
    exit 0
fi

[ -f "$PSK" ] || {
    echo "ERROR: Runtime PSK file missing"
    exit 1
}

[ -f "$CANDIDATE" ] || {
    echo "ERROR: Empty PSK list"
    exit 1
}

reload_psk() {
    RESPONSE=$(hostapd_cli \
        -p /var/run/hostapd \
        -i phy0-ap1 reload_wpa_psk)

    [ "$RESPONSE" = "OK" ]
}

cp -p "$PSK" "$ORIGINAL"

if ! cat "$CANDIDATE" > "$PSK" ||
   ! reload_psk; then

    echo "ERROR: PSK update failed"

    if cat "$ORIGINAL" > "$PSK" &&
       reload_psk; then
        echo "Rollback: OK"
    else
        echo "CRITICAL: Rollback failed"
    fi

    exit 1
fi

echo "PSK update: OK"
