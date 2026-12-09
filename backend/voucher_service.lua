local sqlite3 = require("lsqlite3")
local M = {}

local DB_PATH = "/srv/guestwifi/database/guestwifi.db"

local function result(ok, status, message, extra)
    local r = {
        ok = ok,
        status = status,
        message = message
    }

    if extra then
        for k, v in pairs(extra) do
            r[k] = v
        end
    end

    return r
end

function M.validate(code, client_ip, client_mac)

    if type(code) ~= "string"
        or #code < 1
        or #code > 64
        or not code:match("^[A-Za-z0-9%-]+$") then
        return result(false, "invalid",
            "Invalid voucher format")
    end

    if type(client_mac) ~= "string"
        or not client_mac:match(
            "^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") then
        return result(false, "invalid",
            "Invalid client MAC address")
    end

    if type(client_ip) ~= "string" then
        return result(false, "invalid",
            "Invalid client IP address")
    end

    local a,b,c,d = client_ip:match(
        "^(%d+)%.(%d+)%.(%d+)%.(%d+)$")

    if not a or tonumber(a) ~= 192
        or tonumber(b) ~= 168
        or tonumber(c) ~= 20
        or tonumber(d) < 2
        or tonumber(d) > 254 then
        return result(false, "invalid",
            "Invalid client IP address")
    end

    client_mac = client_mac:lower()

    local db = sqlite3.open(DB_PATH)

    if not db then
        return result(false, "error",
            "Database connection failed")
    end

    db:busy_timeout(5000)
    db:exec("PRAGMA foreign_keys=ON")

    local function finish(data, rollback)
        if rollback then
            db:exec("ROLLBACK")
        end
        db:close()
        return data
    end

    local function fail(message)
        return finish(
            result(false, "error", message), true)
    end

    local function query(sql, ...)
        local stmt = db:prepare(sql)
        if not stmt then return nil, false end

        if stmt:bind_values(...) ~= sqlite3.OK then
            stmt:finalize()
            return nil, false
        end

        local rc = stmt:step()
        local row = nil

        if rc == sqlite3.ROW then
            row = stmt:get_named_values()
        end

        stmt:finalize()
        return row, rc == sqlite3.ROW
            or rc == sqlite3.DONE
    end

    local function execute(sql, ...)
        local stmt = db:prepare(sql)
        if not stmt then return false end

        if stmt:bind_values(...) ~= sqlite3.OK then
            stmt:finalize()
            return false
        end

        local rc = stmt:step()
        stmt:finalize()

        return rc == sqlite3.DONE
    end

    if db:exec("BEGIN IMMEDIATE") ~= sqlite3.OK then
        return fail("Database transaction failed")
    end

    local voucher, ok = query([[
        SELECT id, code, duration_minutes, status,
               first_used_at, expires_at, max_devices, client_mac
        FROM vouchers
        WHERE code = ?
    ]], code)

    if not ok then
        return fail("Database query failed")
    end

    if not voucher then
        return finish(result(false, "invalid",
            "Voucher not found"), true)
    end

    local now = os.time()
    local expires = tonumber(voucher.expires_at)
    local limit = 1

    if voucher.status == "expired" then
        return finish(result(false, "expired",
            "Voucher has expired"), true)
    end

    if voucher.status == "revoked" then
        return finish(result(false, "revoked",
            "Voucher has been revoked"), true)
    end

    if voucher.status == "active" then

        if not expires or now >= expires then
            return finish(result(false, "expired",
                "Voucher time is over"), true)
        end

    elseif voucher.status == "unused" then

        local duration = tonumber(
            voucher.duration_minutes)

        if not duration or duration <= 0 then
            return fail("Invalid voucher duration")
        end

        expires = now + duration * 60

        if not execute([[
            UPDATE vouchers
            SET status='active',
                first_used_at=?,
                expires_at=?,
                client_ip=?,
                client_mac=?
            WHERE id=? AND status='unused'
        ]], now, expires, client_ip,
            client_mac, voucher.id) then
            return fail("Voucher activation failed")
        end

        if db:changes() ~= 1 then
            return fail("Voucher activation failed")
        end

    else
        return finish(result(false, "unavailable",
            "Voucher is unavailable"), true)
    end

    local existing, found = query([[
        SELECT id
        FROM voucher_clients
        WHERE voucher_id=? AND client_mac=?
    ]], voucher.id, client_mac)

    if not found then
        return fail("Client lookup failed")
    end

    local count_row, counted = query([[
        SELECT COUNT(*) AS total
        FROM voucher_clients
        WHERE voucher_id=?
    ]], voucher.id)

    if not counted or not count_row then
        return fail("Device count failed")
    end

    local used = tonumber(count_row.total)

    if voucher.client_mac and
       voucher.client_mac:lower() ~= client_mac then
        return finish(
            result(false, "device_limit",
                "This voucher is already used by another device"),
            true)
    end

    if existing then

        if not execute([[
            UPDATE voucher_clients
            SET client_ip=?, last_seen_at=?
            WHERE id=?
        ]], client_ip, now, existing.id) then
            return fail("Client update failed")
        end

    else

        if used >= limit then
            return finish(
                result(false, "device_limit",
                    "This voucher is already used by another device"),
                true)
        end

        if not execute([[
            INSERT INTO voucher_clients
            (voucher_id, client_mac, client_ip,
             first_seen_at, last_seen_at)
            VALUES (?, ?, ?, ?, ?)
        ]], voucher.id, client_mac,
            client_ip, now, now) then
            return fail("Client registration failed")
        end

        used = used + 1
    end

    if db:exec("COMMIT") ~= sqlite3.OK then
        return fail("Database commit failed")
    end

    return finish(
        result(true, "active", "Voucher is valid", {
            expires_at = expires,
            remaining_minutes =
                math.ceil((expires - now) / 60),
            used_devices = used,
            max_devices = limit
        }), false)
end

return M
