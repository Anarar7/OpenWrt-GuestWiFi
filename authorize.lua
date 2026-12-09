local base = "/srv/guestwifi"
local db = base .. "/database/guestwifi.db"

local service = dofile(
    base .. "/backend/voucher_service.lua"
)

local psk = dofile(
    base .. "/backend/psk_service.lua"
)

local keyid = arg[1]
local ip = arg[2]
local mac = arg[3]

if not keyid or not ip or not mac then
    io.stderr:write("Missing parameters\n")
    os.exit(1)
end

local result = psk.authorize(
    db, service, keyid, ip, mac
)

if not result.ok then
    io.stderr:write(
        result.message or "Authorization denied",
        "\n"
    )
    os.exit(1)
end

local remaining =
    result.expires_at - os.time()

if remaining <= 0 then
    io.stderr:write("Voucher expired\n")
    os.exit(1)
end

local minutes = math.ceil(remaining / 60)


if minutes < 1 then
    io.stderr:write(
        "Insufficient remaining time\n"
    )
    os.exit(1)
end

print(minutes)
