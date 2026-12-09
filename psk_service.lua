local sqlite3 = require("lsqlite3")
local M = {}

local function denied(message)
    return {
        ok = false,
        message = message
    }
end

function M.authorize(db_path, service,
                     keyid, ip, mac)

    if type(keyid) ~= "string"
       or #keyid > 64
       or not keyid:match("^[A-Za-z0-9]+$") then
        return denied("Invalid PSK ID")
    end

    local db = sqlite3.open(db_path)

    if not db then
        return denied("Database unavailable")
    end

    db:busy_timeout(5000)

    local stmt = db:prepare([[
        SELECT v.code
        FROM voucher_psk p
        JOIN vouchers v
        ON v.id = p.voucher_id
        WHERE p.keyid = ?
    ]])

    if not stmt then
        db:close()
        return denied("Database query failed")
    end

    if stmt:bind_values(keyid) ~= sqlite3.OK then
        stmt:finalize()
        db:close()
        return denied("Parameter binding failed")
    end

    local rc = stmt:step()
    local code = nil

    if rc == sqlite3.ROW then
        local row = stmt:get_named_values()
        code = row.code
    end

    stmt:finalize()
    db:close()

    if not code then
        return denied("Unknown PSK ID")
    end

    local result = service.validate(
        code, ip, mac
    )

    if not result.ok then
        return result
    end

    local remaining =
        result.expires_at - os.time()

    if remaining <= 0 then
        return denied("Voucher expired")
    end

    result.remaining_seconds = remaining

    return result
end

return M
