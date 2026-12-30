unpack = unpack or table.unpack
local common = require("common")
local droneName = "MineTaxi"

local launchFlag = common.path .. "launch.pending"
local flightFile = common.path .. "flight.json"
local mode, x, y, z = ...
if mode == "setup" then
    print("Run minetaxi-host serve to make this station discoverable.")
    return
end

if mode == "home" then
    local point = assert(common.point(x, y, z), "Usage: minetaxi-host home <x> <y> <z>")
    local path = common.path .. "home.json"
    if fs.exists(path) then fs.delete(path) end
    common.create("home.json", point)
    print("Return point set.")
    return
end

local drone = assert(peripheral.wrap("right"), "Attach the Drone Interface on the right.")
assert(drone.isConnectedToDrone and drone.getVariable, "The right peripheral must be a Drone Interface.")
local player = assert(peripheral.find("player_detector") or peripheral.find("playerDetector"),
    "Attach a Player Detector.")
local environment = assert(peripheral.find("environment_detector") or peripheral.find("environmentDetector"),
    "Attach an Environment Detector.")
local dispenser = assert(peripheral.wrap("top"), "Place the dispenser above the computer.")
assert(dispenser.list, "The top dispenser must expose its inventory.")

local function stocked()
    for _, stack in pairs(dispenser.list()) do
        if stack.name == "pneumaticcraft:drone" then return true end
    end
    return false
end

local function stationDimension()
    local dimension = environment.getDimension()
    if type(dimension) ~= "string" then return nil end
    if not dimension:find(":", 1, true) and environment.getDimensionProvider then
        dimension = environment.getDimensionProvider()
    end
    return dimension
end

local function sameDimension(username)
    local ok, position
    if player.getPlayer then
        ok, position = pcall(player.getPlayer, username, true)
    else
        ok, position = pcall(player.getPlayerPos, username)
    end
    if not ok or type(position) ~= "table" then
        return nil, "The Player Detector cannot locate " .. username .. "."
    end
    local dimension = stationDimension()
    if not dimension then
        return nil, "The Environment Detector could not read the station dimension."
    end
    if type(position.dimension) ~= "string" then
        return nil, "The Player Detector could not verify " .. username .. "'s dimension."
    end
    if position.dimension ~= dimension then
        return nil, "Pickup refused. " .. username .. " is in another dimension."
    end
    if type(position.x) ~= "number" or type(position.y) ~= "number" or type(position.z) ~= "number" then
        return nil, "The Player Detector could not read " .. username .. "'s coordinates."
    end
    return position
end

local function playerBlock(position, height)
    return assert(common.point(math.floor(position.x), math.floor(position.y) + height,
        math.floor(position.z)), "Player outside the supported world bounds.")
end

local function droneBlock()
    local a, b, c = drone.getVariable("$drone_pos")
    if type(a) == "table" then
        a, b, c = a.x or a[1], a.y or a[2], a.z or a[3]
    end
    return common.point(a, b, c)
end

local function waitFor(seconds, condition)
    local expires = os.epoch("utc") + seconds * 1000
    repeat
        if condition() then return true end
        sleep(0.2)
    until os.epoch("utc") >= expires
    return false
end

local function filterPlayer(username)
    drone.clearWhitelistText()
    drone.clearBlacklistText()
    drone.addWhitelistText("'" .. username .. "'")
    drone.addBlacklistText("!@player")
end

local function act(action, point, radius, timeout)
    assert(drone.isConnectedToDrone(), "The drone disconnected.")
    drone.clearArea()
    if radius then
        drone.addArea(point.x - radius, point.y - 1, point.z - radius,
            point.x + radius, point.y + 2, point.z + radius, "filled")
    else
        drone.addArea(point.x, point.y, point.z)
    end
    drone.setAction(action)
    sleep(0.2)
    local done = waitFor(timeout, function()
        assert(drone.isConnectedToDrone(), "The drone disconnected.")
        return drone.isActionDone()
    end)
    if not done then drone.abortAction() end
    return done
end

local function near(a, b, horizontal, vertical)
    return a and b and math.abs(a.x - b.x) <= horizontal
        and math.abs(a.z - b.z) <= horizontal and math.abs(a.y - b.y) <= vertical
end

local flightLimitSquared = 30 * 30

local function needsTeleport(from, to)
    local dx, dy, dz = to.x - from.x, to.y - from.y, to.z - from.z
    return dx * dx + dy * dy + dz * dz >= flightLimitSquared
end

local airPerTeleport = 10000

local function droneVolume()
    local ok, upgrades = pcall(drone.getUpgrades, "volume")
    if ok and type(upgrades) == "number" and upgrades > 0 then
        return math.floor(24000 * math.sqrt(upgrades))
    end
    return 12000
end

local function requireAirFor(jumps)
    if jumps == 0 then return end
    assert(drone.getDronePressure() * droneVolume() >= jumps * airPerTeleport,
        "Insufficient air for the planned teleports. Recharge the drone.")
end

local function travelTo(point, stage, home)
    local origin = assert(droneBlock(), "Could not read the drone position.")
    if near(origin, point, 0, 0) then return end

    local teleport = needsTeleport(origin, point)
    local returnJumps = home and needsTeleport(point, home) and 1 or 0
    requireAirFor((teleport and 1 or 0) + returnJumps)
    if not teleport then
        assert(act("goto", point, nil, 90) and near(droneBlock(), point, 0, 0),
            "The drone could not fly to " .. stage .. ".")
        return
    end

    local volume = droneVolume()
    local startingAir = drone.getDronePressure() * volume

    drone.abortAction()
    drone.clearArea()
    drone.addArea(point.x, point.y, point.z)
    drone.setAction("teleport")

    local arrived, failure, attemptSeen
    waitFor(20, function()
        assert(drone.isConnectedToDrone(), "The drone disconnected during teleport.")
        -- The native widget can spend air even when a blocked jump fails.
        local attempted = startingAir - drone.getDronePressure() * volume >= airPerTeleport / 2
        local position = droneBlock()
        if not position then return false end
        local atTarget = near(position, point, 0, 0)
        if atTarget and attempted then
            arrived = true
            return true
        end
        if attempted and attemptSeen then
            failure = "The drone's jump to " .. stage .. " was blocked. Check the target block and chunk."
            return true
        end
        attemptSeen = attempted
        if not atTarget and not near(position, origin, 2, 2) then
            failure = "The drone moved away without teleporting to " .. stage .. "."
            return true
        end
        return false
    end)
    if not arrived then
        drone.abortAction()
        error(failure or ("The drone could not confirm its teleport to " .. stage .. "."), 0)
    end
end

local function exportPassenger(destination)
    drone.clearWhitelistText()
    drone.clearBlacklistText()
    assert(act("entity_export", destination, nil, 12),
        "Passenger export timed out. The drone is waiting at the drop-off.")
end

local function clearFlight()
    if fs.exists(flightFile) then fs.delete(flightFile) end
    if fs.exists(launchFlag) then fs.delete(launchFlag) end
end

local function returnHome(home, rider)
    drone.abortAction()
    travelTo(home, "the station")
    if rider then exportPassenger(home) end
    drone.setAction("suicide")
    assert(waitFor(8, function() return not drone.isConnectedToDrone() end),
        "The drone did not terminate at the station.")
    clearFlight()
end

local function recovery()
    local flight = common.read("flight.json")
    local home = flight and flight.home or common.read("home.json")
    assert(home and drone.isConnectedToDrone(), "Recovery needs a connected drone and a saved return point.")
    returnHome(home, flight and flight.rider)
    print("Drone returned.")
end

if mode == "recover" then
    assert(not _G.mineTaxiInFlight, "Wait for the current flight to finish.")
    return recovery()
end

local function stationProblem()
    if _G.mineTaxiInFlight then return "A trip is active." end
    if fs.exists(launchFlag) or fs.exists(flightFile) or drone.isConnectedToDrone() then
        return "Station needs attention. Check the previous drone at the interface."
    end
    if not stocked() then return "The dispenser is waiting for a drone." end
end

if mode == "check" then
    print(stationProblem() or "Station ready. Drone loaded.")
    return
end
if mode == "reset" then
    assert(not _G.mineTaxiInFlight and not drone.isConnectedToDrone(), "A drone is still in use.")
    assert(x == "confirmed", "Check the previous drone, then run minetaxi-host reset confirmed.")
    clearFlight()
    print("Station cleared for another launch.")
    return
end
if mode ~= "serve" then
    print("Usage: minetaxi-host serve | setup | check | home | recover | reset")
    return
end
assert(not _G.mineTaxiRunning, "The MineTaxi host is already running.")
common.openModem("back")
local stationID = os.getComputerID()
local started = os.epoch("utc")
local channels = {}
local rideActions = {pickup = true, ["to-me"] = true, ["to-them"] = true}
local job

local function destinationFor(request)
    if request.destinationPlayer then
        local position, reason = sameDimension(request.destinationPlayer)
        if not position then return nil, reason end
        return playerBlock(position, 1)
    end
    return request.destination
end

local function dispatch(request, update)
    local rider = request.rider
    assert(sameDimension(rider))
    assert(destinationFor(request))
    assert(not drone.isConnectedToDrone(), "A drone is already connected.")
    assert(stocked(), "The dispenser is waiting for a drone.")
    assert(redstone.getInput("top") == false, "The dispenser side already has a redstone signal.")
    common.create("launch.pending", true)
    redstone.setOutput("top", true)
    sleep(0.3)
    redstone.setOutput("top", false)
    assert(waitFor(12, drone.isConnectedToDrone),
        "The dispensed drone did not connect. Check its Computer Control program and pressure.")

    local home = common.read("home.json") or assert(droneBlock(), "Cannot read the launch position.")
    common.create("flight.json", {home = home, rider = rider})
    local held = false
    local arrived, result = pcall(function()
        if drone.getDroneName() ~= droneName then
            drone.setRenameString(droneName)
            drone.setAction("rename")
            assert(waitFor(5, function() return drone.getDroneName() == droneName end),
                "The Drone Interface could not set the MineTaxi nametag.")
        end
        update(droneName .. " launched for " .. rider .. ".")
        filterPlayer(rider)
        for attempt = 1, 2 do
            local position = assert(sameDimension(rider))
            local pickupPosition = droneBlock()
            if not near(position, pickupPosition, 1, 2) then
                update("Heading to " .. rider .. "'s pickup point.")
                travelTo(playerBlock(position, 1), "the pickup point", home)
                position = assert(sameDimension(rider))
                pickupPosition = droneBlock()
            end
            if near(position, pickupPosition, 2, 3) then
                local dropOff = assert(destinationFor(request))
                local dropOffJumps = needsTeleport(pickupPosition, dropOff) and 1 or 0
                local homeJumps = needsTeleport(dropOff, home) and 1 or 0
                requireAirFor(dropOffJumps + homeJumps)
                local point = playerBlock(position, 0)
                if act("entity_import", point, 2, 35) and near(assert(sameDimension(rider)), droneBlock(), 2, 3) then
                    held = true
                    break
                end
            end
        end
        assert(held, "The drone could not pick you up. Stay in its pickup area.")
        local destination = assert(destinationFor(request))
        update("Rider picked up. Heading to the destination.")
        travelTo(destination, "the destination", home)
        assert(waitFor(3, function()
            return near(sameDimension(rider), droneBlock(), 2, 3)
        end), "The rider did not reach the destination.")
        return destination
    end)
    if arrived then
        exportPassenger(result)
        update("Passenger exported at the destination. Returning to the station.")
        returnHome(home)
    else
        update("Trip interrupted. Attempting to return the drone to the station.")
        returnHome(home, held and rider or nil)
        error(result, 0)
    end
end

local function planRide(action, request)
    if not common.validUsername(request.player) then
        return nil, "Enter a valid Minecraft username."
    end

    local trip = {rider = request.player}
    if action == "to-me" then
        trip.destinationPlayer = request.username
    elseif action == "to-them" then
        trip.rider, trip.destinationPlayer = request.username, request.player
    else
        local point = request.destination
        trip.destination = type(point) == "table" and common.point(point.x, point.y, point.z)
        if not trip.destination then return nil, "Enter valid block coordinates." end
    end
    if trip.destinationPlayer and request.player:lower() == request.username:lower() then
        return nil, "Select another player for this shortcut."
    end
    local position, reason = sameDimension(trip.rider)
    if not position then return nil, reason end
    local destination, destinationError = destinationFor(trip)
    if not destination then return nil, destinationError end

    local problem = stationProblem()
    if problem then return nil, problem, true end
    return trip, nil, true
end

local function sendRoster(channel, id)
    local names = {}
    for _, name in pairs(player.getOnlinePlayers()) do
        if type(name) == "string" and name ~= "" then names[#names + 1] = name end
    end
    table.sort(names, function(a, b) return a:lower() < b:lower() end)
    local pageSize = 64
    local pages = math.max(1, math.ceil(#names / pageSize))
    for page = 1, pages do
        local first = (page - 1) * pageSize + 1
        local last = math.min(#names, first + pageSize - 1)
        local players = {table.unpack(names, first, last)}
        channel.send({players = players, page = page, pages = pages, done = page == pages}, id)
    end
end

local function receiveRequests()
    while true do
        local sender, packet = rednet.receive(common.protocol)
        if common.validPeer(sender) and type(packet) == "table" then
            local channel = channels[sender] or common.channel(sender, started)
            local request, id = channel.receive(sender, packet)
            if request and common.validUsername(request.username) then
                channels[sender] = channel
                local action = request.action
                if action == "status" then
                    channel.send({message = stationProblem() or "Station ready. Drone loaded.",
                        dimension = stationDimension(), done = true}, id)
                elseif action == "players" then
                    sendRoster(channel, id)
                elseif action == "route" and rideActions[request.ride] then
                    local trip, reason, inDimension = planRide(request.ride, request)
                    channel.send({ready = trip ~= nil, inDimension = inDimension,
                        dimension = stationDimension(), message = reason, done = true}, id)
                elseif rideActions[action] then
                    local trip, reason = planRide(action, request)
                    if reason then
                        channel.send({message = reason, done = true}, id)
                    else
                        _G.mineTaxiInFlight = true
                        trip.id, trip.channel = id, channel
                        job = trip
                        channel.send({message = "Pickup accepted for " .. trip.rider .. "."}, id)
                        os.queueEvent("minetaxi_job")
                    end
                end
            end
        end
    end
end

local function flyJobs()
    while true do
        os.pullEvent("minetaxi_job")
        if job then
            local function update(message, done)
                print(message)
                pcall(job.channel.send, {message = message, done = done}, job.id)
            end
            local ok, reason = pcall(dispatch, job, update)
            redstone.setOutput("top", false)
            if ok then
                update("Trip complete. Drone returned as an item.", true)
            else
                local detail = tostring(reason):gsub("^.-:%d+: ", "")
                update(detail:sub(1, 240), true)
            end
            job = nil
            _G.mineTaxiInFlight = nil
        end
    end
end

_G.mineTaxiRunning = true
local hosted = false
local ok, reason = pcall(function()
    rednet.host(common.protocol, "minetaxi-" .. stationID)
    hosted = true
    print("MineTaxi listening on the back modem.")
    parallel.waitForAny(receiveRequests, flyJobs)
end)
if hosted then rednet.unhost(common.protocol) end
redstone.setOutput("top", false)
_G.mineTaxiRunning = nil
_G.mineTaxiInFlight = nil
if not ok and reason ~= "Terminated" then error(reason, 0) end
