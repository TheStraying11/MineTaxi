local sha = require("sha256")
local ccCrypt = require("ccCrypt")

local common = {
    protocol = "minetaxi/1",
    path = "/minetaxi/",
}

local function bytes(value, length)
    if type(value) ~= "table" or #value ~= length then return false end
    for index = 1, length do
        local byte = value[index]
        if type(byte) ~= "number" or byte % 1 ~= 0 or byte < 0 or byte > 255 then
            return false
        end
    end
    return true
end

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

local function validPeer(id)
    return type(id) == "number" and id >= 0 and id <= 2147483647
        and id % 1 == 0 and id ~= os.getComputerID()
end

function common.credentials()
    local config = common.read("credentials.json")
    if type(config) == "table" and common.validUsername(config.username)
        and validPeer(config.peer) and bytes(config.key, 32) then
        return config
    end
    error("MineTaxi needs setup. Run this program with the setup argument.", 0)
end

function common.setup(peerRole)
    if fs.exists(common.path .. "credentials.json") then
        common.credentials()
        print("MineTaxi is already configured.")
        return
    end
    write("Minecraft username: ")
    local username = read()
    assert(common.validUsername(username), "Enter a valid Minecraft username.")
    write(peerRole .. " computer ID: ")
    local peer = tonumber(read())
    assert(validPeer(peer), "Enter the other computer's ID. Run id on that computer to find it.")
    write("Shared MineTaxi password: ")
    local password = read("*")
    assert(#password >= 16, "Use at least 16 characters.")
    write("Confirm password: ")
    assert(password == read("*"), "Passwords differ.")
    print("Deriving the MineTaxi key. This can take several minutes.")
    local key = sha.pbkdf2(password, username:lower(), 600000, 32)
    common.create("credentials.json", {username = username, peer = peer, key = key})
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
    local modem
    if side then
        modem = peripheral.wrap(side)
    else
        modem = peripheral.find("modem", function(_, device) return device.isWireless() end)
    end
    assert(modem and modem.isWireless and modem.isWireless(),
        "Attach a wireless modem" .. (side and (" on the " .. side) or "") .. ".")
    local name = peripheral.getName(modem)
    if not rednet.isOpen(name) then rednet.open(name) end
end

function common.channel(key, peer)
    local id = os.getComputerID()
    local encKey = sha.hmac(common.protocol .. "/encryption", key)
    local macKey = sha.hmac(common.protocol .. "/authentication", key)
    local nonceKey = sha.hmac(common.protocol .. "/nonce", key)
    local cipher = ccCrypt(encKey)
    local window = 30000
    local started = os.epoch("utc")
    local serial, seen = 0, {}
    local channel = {}

    local function header(from, to, time, requestID)
        return ("%s|%d|%d|%.0f|%s|"):format(common.protocol, from, to, time, requestID or "")
    end

    local function mac(prefix, packet)
        return sha.hmac(prefix .. string.char(table.unpack(packet[1]))
            .. string.char(table.unpack(packet[2])), macKey)
    end

    function channel.send(message, requestID)
        local time = os.epoch("utc")
        local prefix = header(id, peer, time, requestID)
        local data = textutils.serialiseJSON(message)
        serial = serial + 1
        local noise = string.char(table.unpack(cipher:genIV(12)))
        local nonce = sha.hmac(prefix .. serial .. "|" .. noise .. data, nonceKey)
        local sender = ccCrypt(encKey)
        function sender:genIV() return {table.unpack(nonce, 1, 12)} end
        local packet = sender:encrypt(data)
        packet.time = time
        packet.mac = mac(prefix, packet)
        assert(rednet.send(peer, packet, common.protocol), "The modem could not send the request.")
        return packet.mac:toHex()
    end

    function channel.receive(from, packet, requestID)
        local now = os.epoch("utc")
        local limit = requestID and 2048 or 512
        if from ~= peer or type(packet) ~= "table" or type(packet.time) ~= "number"
            or packet.time % 1 ~= 0 or (not requestID and packet.time <= started)
            or packet.time < now - window or packet.time > now + 1000
            or not bytes(packet[1], 12) or not bytes(packet.mac, 32)
            or type(packet[2]) ~= "table" or #packet[2] > limit
            or not bytes(packet[2], #packet[2]) then return nil end

        local expected = mac(header(from, id, packet.time, requestID), packet)
        if not expected:isEqual(packet.mac) then return nil end
        local tag = expected:toHex()
        if seen[tag] then return nil end
        for old, expiry in pairs(seen) do
            if expiry < now then seen[old] = nil end
        end
        seen[tag] = packet.time + window
        local ok, message = pcall(textutils.unserialiseJSON, cipher:decrypt(packet))
        if ok and type(message) == "table" then return message, tag end
    end

    return channel
end

return common
