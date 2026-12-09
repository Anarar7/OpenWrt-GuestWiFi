#!/bin/sh

BASE="/srv/guestwifi"
LOG="/tmp/guestwifi-psk.log"

IFACE="$1"
EVENT="$2"
MAC="$3"
KEYID="${4#keyid=}"

log() {
    printf '%s | %s\n' \
    "$(date '+%Y-%m-%d %H:%M:%S')" \
    "$*" >> "$LOG"
}

[ "$IFACE" = "phy0-ap1" ] || exit 0
[ "$EVENT" = "AP-STA-CONNECTED" ] || exit 0

printf '%s\n' "$MAC" |
grep -Eq '^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$' ||
exit 1

case "$KEYID" in
    ""|*[!a-zA-Z0-9]*) exit 1 ;;
esac

trace() {
    read -r UP REST < /proc/uptime
    printf '%s | %s | %s\n' \
    "$UP" "$MAC" "$*" >> /tmp/guestwifi-timing.log
}

disconnect() {
    ndsctl deauth "$MAC" >/dev/null 2>&1 || true

    hostapd_cli -p /var/run/hostapd \
    -i phy0-ap1 deauthenticate "$MAC" \
    >/dev/null 2>&1 || true
}

(
    trace EVENT_START
    IP=""

    for N in $(seq 1 400); do

        iw dev phy0-ap1 station dump |
        grep -qi "^Station $MAC " || exit 0

        IP=$("$BASE/psk/find-ip.sh" "$MAC" 2>/dev/null) || IP=""

        if [ -n "$IP" ]; then
            break
        fi

        sleep 0.05 || { disconnect; exit 1; }
    done

    if [ -z "$IP" ]; then
        log "DENIED: IP unavailable $MAC"
        disconnect
        exit 1
    fi

    trace IP_READY
    exec 9>/tmp/guestwifi-operation.lock

    if ! flock -x 9; then
        disconnect
        exit 1
    fi

    iw dev phy0-ap1 station dump |
    grep -qi "^Station $MAC " || exit 0

    trace VALIDATION_START
    MINUTES=$(lua \
        "$BASE/psk/authorize.lua" \
        "$KEYID" "$IP" "$MAC" 2>>"$LOG")

    if [ "$?" -ne 0 ]; then
        log "DENIED: $MAC $KEYID"
        disconnect
        exit 1
    fi

    case "$MINUTES" in
        ""|*[!0-9]*)
            disconnect
            exit 1
            ;;
    esac

    [ "$MINUTES" -ge 1 ] || {
        disconnect
        exit 1
    }

    trace VALIDATION_OK
    trace PSK_UPDATE_START
    if ! "$BASE/psk/psk-apply.sh" apply >>"$LOG" 2>&1
    then
        log "PSK UPDATE FAILED: $MAC"
        disconnect
        exit 1
    fi

    trace PSK_UPDATE_OK
    STATE=$(ndsctl json "$IP" 2>/dev/null |
    jsonfilter -e '@.state' 2>/dev/null)

    if [ "$STATE" = "Authenticated" ]; then
        ndsctl deauth "$MAC" >>"$LOG" 2>&1 || {
            disconnect
            exit 1
        }
    fi

    for N in $(seq 1 3); do

        iw dev phy0-ap1 station dump |
        grep -qi "^Station $MAC " || exit 0

        trace NDS_AUTH_START
        ndsctl auth "$IP" "$MINUTES" \
        >>"$LOG" 2>&1 || true

        STATE=$(ndsctl json "$IP" 2>/dev/null |
        jsonfilter -e '@.state' 2>/dev/null)

        if [ "$STATE" = "Authenticated" ]; then
            trace NDS_AUTH_OK
            log "AUTHORIZED: $MAC $IP $KEYID ${MINUTES}min"
            exit 0
        fi

        sleep 1
    done

    log "AUTH FAILED: $MAC"
    disconnect

) </dev/null >/dev/null 2>&1 &

exit 0
