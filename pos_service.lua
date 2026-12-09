local sqlite3 = require("lsqlite3")
local M = {}

function M.random_hex(n)
    local f = assert(io.open("/dev/urandom", "rb"))
    local b = f:read(n)
    f:close()
    assert(b and #b == n)
    return (b:gsub(".", function(c)
        return string.format("%02x", c:byte())
    end))
end

local function execute(db, sql, ...)
    local s = assert(db:prepare(sql))
    local rc = s:bind_values(...)
    if rc == sqlite3.OK then
        rc = s:step()
    end
    s:finalize()
    assert(rc == sqlite3.DONE, "Database write failed")
end

local function query(db, sql, ...)
    local s = assert(db:prepare(sql))
    assert(s:bind_values(...) == sqlite3.OK)
    local rc = s:step()
    local row
    if rc == sqlite3.ROW then
        row = s:get_named_values()
    end
    s:finalize()
    assert(rc == sqlite3.ROW or rc == sqlite3.DONE)
    return row
end

local function integer(value, minimum, maximum)
    local n = tonumber(value)
    assert(n and n == math.floor(n)
        and n >= minimum and n <= maximum,
        "Invalid numeric value")
    return n
end

function M.issue(path, form)
    local request = form.request_id or ""
    assert(#request == 32 and
        request:match("^[0-9a-f]+$"),
        "Invalid request ID")

    local db = assert(sqlite3.open(path))
    db:busy_timeout(5000)

    local ok, result = pcall(function()
        assert(db:exec("PRAGMA foreign_keys=ON")
            == sqlite3.OK)

        assert(db:exec("BEGIN IMMEDIATE")
            == sqlite3.OK)

        local previous = query(db, [[
            SELECT id FROM pos_receipt_vouchers
            WHERE request_id=?
        ]], request)

        if previous then
            assert(db:exec("COMMIT") == sqlite3.OK)
            return previous.id
        end

        local receipt_id
        local duration
        local now = os.time()

        if form.action == "create" then
            local item = form.item_name or ""
            assert(#item > 0 and #item <= 120
                and not item:find("%c"),
                "Invalid item name")

            local quantity =
                integer(form.quantity, 1, 1000)

            local price =
                integer(form.unit_price, 0, 100000000)

            duration =
                integer(form.duration, 1, 10080)

            execute(db, [[
                INSERT INTO pos_receipts
                (request_id,item_name,quantity,
                 unit_price,total_amount,
                 duration_minutes,created_at)
                VALUES (?,?,?,?,?,?,?)
            ]], request,item,quantity,price,
                quantity*price,duration,now)

            receipt_id = db:last_insert_rowid()

        elseif form.action == "reprint" then

            receipt_id =
                integer(form.receipt_id, 1, 2147483647)

            local receipt = query(db, [[
                SELECT duration_minutes
                FROM pos_receipts WHERE id=?
            ]], receipt_id)

            assert(receipt, "Receipt not found")
            duration = receipt.duration_minutes
        else
            error("Invalid action")
        end

        local code = M.random_hex(6):upper()
        local keyid = "V" .. M.random_hex(8)
        local password = M.random_hex(16)

        execute(db, [[
            INSERT INTO vouchers
            (code,duration_minutes,created_at,
             status,max_devices)
            VALUES (?,?,?,'unused',1)
        ]], code,duration,now)

        local voucher_id = db:last_insert_rowid()

        execute(db, [[
            INSERT INTO voucher_psk
            (voucher_id,keyid,passphrase)
            VALUES (?,?,?)
        ]], voucher_id,keyid,password)

        local number = query(db, [[
            SELECT COALESCE(MAX(print_number),0)+1
            AS next_number
            FROM pos_receipt_vouchers
            WHERE receipt_id=?
        ]], receipt_id).next_number

        execute(db, [[
            INSERT INTO pos_receipt_vouchers
            (receipt_id,voucher_id,request_id,
             print_number,created_at)
            VALUES (?,?,?,?,?)
        ]], receipt_id,voucher_id,request,
            number,now)

        local print_id = db:last_insert_rowid()

        assert(db:exec("COMMIT") == sqlite3.OK)
        return print_id
    end)

    if not ok then
        db:exec("ROLLBACK")
    end

    db:close()

    if not ok then
        return nil, result
    end

    return result
end

return M
