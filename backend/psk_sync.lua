local sqlite3 = require("lsqlite3")
local M = {}

function M.render(db_path, output_path)

    local db = sqlite3.open(db_path)
    assert(db, "Database open failed")

    db:busy_timeout(5000)

    local stmt = assert(db:prepare([[
        SELECT p.keyid, p.passphrase,
               v.status, v.client_mac
        FROM voucher_psk p
        JOIN vouchers v ON v.id=p.voucher_id
        WHERE v.status='unused'
        OR (
            v.status='active'
            AND v.expires_at > ?
        )
        ORDER BY v.id
    ]]))

    assert(stmt:bind_values(os.time()) == sqlite3.OK)

    local lines = {}

    while true do

        local rc = stmt:step()

        if rc == sqlite3.DONE then
            break
        end

        assert(rc == sqlite3.ROW, "Query failed")

        local row = stmt:get_named_values()

        assert(row.keyid:match("^[A-Za-z0-9]+$"))
        assert(#row.passphrase == 32)
        assert(row.passphrase:match("^%x+$"))

        local mac = "00:00:00:00:00:00"

        if row.status == "active" then
            mac = assert(row.client_mac)
            assert(mac:match(
                "^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$"
            ))
            mac = mac:lower()
        end

        lines[#lines+1] =
            "keyid=" .. row.keyid ..
            " " .. mac ..
            " " .. row.passphrase
    end

    stmt:finalize()
    db:close()

    local temp = output_path .. ".new"

    local f = assert(io.open(temp, "w"))

    for _, line in ipairs(lines) do
        assert(f:write(line, "\n"))
    end

    assert(f:close())
    assert(os.rename(temp, output_path))

    return #lines
end

return M
