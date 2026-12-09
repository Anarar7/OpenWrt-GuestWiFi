local sqlite3 = require("lsqlite3")
local M = {}

local function random_hex(n)
    local f = assert(io.open("/dev/urandom", "rb"))
    local bytes = f:read(n)
    f:close()

    assert(bytes and #bytes == n)

    return (bytes:gsub(".", function(c)
        return string.format("%02x", c:byte())
    end))
end

function M.create(db_path, duration)

    duration = tonumber(duration)

    if not duration
       or duration < 1
       or duration > 10080
       or duration ~= math.floor(duration) then
        return nil, "Invalid duration"
    end

    local code = random_hex(6):upper()
    local keyid = "V" .. random_hex(8)
    local password = random_hex(16)

    local db = sqlite3.open(db_path)

    if not db then
        return nil, "Database unavailable"
    end

    db:busy_timeout(5000)

    local function fail(message)
        db:exec("ROLLBACK")
        db:close()
        return nil, message
    end

    if db:exec("PRAGMA foreign_keys=ON")
       ~= sqlite3.OK then
        return fail("Foreign key setup failed")
    end

    if db:exec("BEGIN IMMEDIATE")
       ~= sqlite3.OK then
        return fail("Transaction failed")
    end

    local stmt = db:prepare([[
        INSERT INTO vouchers
        (code, duration_minutes, created_at,
         status, max_devices)
        VALUES (?, ?, ?, 'unused', 1)
    ]])

    if not stmt then
        return fail("Voucher query failed")
    end

    local rc = stmt:bind_values(
        code, duration, os.time()
    )

    if rc == sqlite3.OK then
        rc = stmt:step()
    end

    stmt:finalize()

    if rc ~= sqlite3.DONE then
        return fail("Voucher creation failed")
    end

    local id = db:last_insert_rowid()

    stmt = db:prepare([[
        INSERT INTO voucher_psk
        (voucher_id, keyid, passphrase)
        VALUES (?, ?, ?)
    ]])

    if not stmt then
        return fail("PSK query failed")
    end

    rc = stmt:bind_values(id, keyid, password)

    if rc == sqlite3.OK then
        rc = stmt:step()
    end

    stmt:finalize()

    if rc ~= sqlite3.DONE then
        return fail("PSK creation failed")
    end

    if db:exec("COMMIT") ~= sqlite3.OK then
        return fail("Commit failed")
    end

    db:close()

    return {
        id = id,
        code = code,
        keyid = keyid,
        passphrase = password,
        duration_minutes = duration
    }
end

return M
