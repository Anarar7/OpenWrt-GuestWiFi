#!/bin/sh

umask 077

DB="/srv/guestwifi/database/guestwifi.db"
LOG="/var/log/guestwifi-precise-expiry.log"

log() {
    printf '%s | %s\n' \
        "$(date '+%Y-%m-%d %H:%M:%S')" \
        "$*" >> "$LOG"
}

READY=0

for N in $(seq 1 90); do
    if grep -q ' /srv/guestwifi ' /proc/mounts &&
       [ -f "$DB" ] &&
       ndsctl status >/dev/null 2>&1 &&
       [ "$(hostapd_cli -p /var/run/hostapd \
       -i phy0-ap1 ping 2>/dev/null)" = "PONG" ]; then
        READY=1
        break
    fi
    sleep 2
done

[ "$READY" = "1" ] || exit 1

log "Precise expiry worker started"

LAST_SYNC=0
RETRY=0

while true; do

    NOW=$(date +%s)

    DUE=$(sqlite3 -bail -cmd '.timeout 1000' "$DB" \
        "SELECT COUNT(*) FROM vouchers
        WHERE status='active'
        AND expires_at IS NOT NULL
        AND expires_at <= $NOW;" 2>/dev/null)

    if [ "$?" -ne 0 ]; then
        sleep 1
        continue
    fi

    case "$DUE" in
        ''|*[!0-9]*)
            sleep 1
            continue
            ;;
    esac

    if [ "$DUE" -gt 0 ] ||
       [ "$RETRY" -eq 1 ] ||
       [ "$((NOW - LAST_SYNC))" -ge 60 ]; then

        if [ "$DUE" -gt 0 ]; then
            log "Detected expired vouchers: $DUE"
        fi

        if /usr/bin/guestwifi-psk-expire; then
            LAST_SYNC=$(date +%s)
            RETRY=0

            if [ "$DUE" -gt 0 ]; then
                log "Expiry processing completed"
            fi
        else
            RETRY=1
            log "Expiry processing failed; retry"
        fi
    fi

    sleep 1

done
