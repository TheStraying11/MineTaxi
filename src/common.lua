local common = {
    protocol = "minetaxi/2",
    path = "/minetaxi/",
}

function common.read(name)
    local file = fs.open(common.path .. name, "r")
    if not file then return nil end
    local contents = file.readAll()
    file.close()
    return textutils.unserialiseJSON(contents)
end

-- Callers save new state files and explicitly remove them when the operation finishes.
function common.create(name, value)
    local path = common.path .. name
    assert(not fs.exists(path), name .. " already exists")
    local temp = path .. ".tmp"
    local file = assert(fs.open(temp, "w"))
    file.write(textutils.serialiseJSON(value))
    file.close()
    fs.move(temp, path)
end

function common.validUsername(name)
    return type(name) == "string" and #name <= 16 and name:match("^[A-Za-z0-9_]+$") ~= nil
end

function common.validPeer(id)
    return type(id) == "number" and id >= 0 and id <= 2147483647
        and id % 1 == 0 and id ~= os.getComputerID()
end

function common.credentials()
    local config = common.read("credentials.json")
    if type(config) == "table" and common.validUsername(config.username) then
        return config
    end
    error("MineTaxi needs setup. Run this program with the setup argument.", 0)
end

function common.setup()
    if fs.exists(common.path .. "credentials.json") then
        common.credentials()
        print("MineTaxi is already configured.")
        return
    end
    write("Minecraft username: ")
    local username = read()
    assert(common.validUsername(username), "Enter a valid Minecraft username.")
    common.create("credentials.json", {username = username})
    print("MineTaxi setup complete.")
end

function common.point(x, y, z)
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    if not x or not y or not z or x % 1 ~= 0 or y % 1 ~= 0 or z % 1 ~= 0 then return nil end
    if math.abs(x) >= 30000000 or math.abs(z) >= 30000000 or y < -2048 or y > 2047 then
        return nil
    end
    return {x = x, y = y, z = z}
end

function common.openModem(side)
    if side then
        local modem = peripheral.wrap(side)
        assert(modem and modem.isWireless and modem.isWireless(), "Attach a wireless modem on the " .. side .. ".")
        if not rednet.isOpen(side) then rednet.open(side) end
        return
    end
    local modems = {peripheral.find("modem", function(_, device) return device.isWireless() end)}
    assert(#modems > 0, "Attach a wireless modem.")
    for _, modem in pairs(modems) do
        local name = peripheral.getName(modem)
        if not rednet.isOpen(name) then rednet.open(name) end
    end
end

function common.channel(peer, started)
    assert(common.validPeer(peer), "Invalid peer computer ID.")
    local window = 30000
    started = started or os.epoch("utc")
    local serial, seen = 0, {}
    local channel = {}

    function channel.send(message, requestID)
        local time = os.epoch("utc")
        serial = serial + 1
        local id = ("%.0f:%d"):format(time, serial)
        local packet = {
            id = id,
            time = time,
            replyTo = requestID,
            data = textutils.serialiseJSON(message),
        }
        assert(rednet.send(peer, packet, common.protocol), "The modem could not send the request.")
        return id
    end

    function channel.receive(from, packet, requestID)
        local now = os.epoch("utc")
        local limit = requestID and 2048 or 512
        if from ~= peer or type(packet) ~= "table" or type(packet.time) ~= "number"
            or packet.time % 1 ~= 0 or (not requestID and packet.time < started)
            or packet.time < now - window or packet.time > now + 1000
            or type(packet.id) ~= "string" or #packet.id > 64
            or not packet.id:match("^%d+:%d+$")
            or packet.replyTo ~= requestID
            or type(packet.data) ~= "string" or #packet.data > limit then return nil end

        local time = packet.id:match("^(%d+):")
        if tonumber(time) ~= packet.time or seen[packet.id] then return nil end
        local ok, message = pcall(textutils.unserialiseJSON, packet.data)
        if not ok or type(message) ~= "table" then return nil end

        for old, expiry in pairs(seen) do
            if expiry < now then seen[old] = nil end
        end
        seen[packet.id] = packet.time + window
        return message, packet.id
    end

    return channel
end

return common
