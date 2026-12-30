unpack = unpack or table.unpack
local common = require("common")

local command = ...
if command == "setup" then return common.setup() end
if command and command ~= "status" then
    print("Use minetaxi to select a player, or minetaxi status.")
    return
end

local config = common.credentials()
common.openModem()
local channels = {}

local function channelFor(id)
    if not channels[id] then channels[id] = common.channel(id) end
    return channels[id]
end

local function contactHosts(request)
    request.username = config.username
    local pending, count = {}, 0
    for _, id in pairs({rednet.lookup(common.protocol)}) do
        if common.validPeer(id) and not pending[id] then
            local channel = channelFor(id)
            pending[id] = {channel = channel, requestID = channel.send(request)}
            count = count + 1
        end
    end
    return pending, count
end

local function queryHosts(request, acceptReply)
    local pending = contactHosts(request)
    local expires = os.epoch("utc") + 10000
    while next(pending) do
        local remaining = (expires - os.epoch("utc")) / 1000
        if remaining <= 0 then break end
        local id, packet = rednet.receive(common.protocol, remaining)
        if not id then break end
        local station = pending[id]
        if station then
            local reply = station.channel.receive(id, packet, station.requestID)
            if reply and acceptReply(id, reply) then pending[id] = nil end
        end
    end
end

local function selectTrip()
    local obsi = require("obsi")
    local graphics = obsi.graphics
    local ui = require("simpleConcepts").ui
    local dropdown, options, trip
    local buttons = {}
    local coords = ""
    local notice = "Loading players..."
    local pending, directoryTimer
    local roster, responses

    local function finishDirectory()
        options = {}
        for _, name in pairs(roster) do options[#options + 1] = name end
        table.sort(options, function(a, b) return a:lower() < b:lower() end)
        if dropdown then dropdown:setOptions(options) end
        if directoryTimer then os.cancelTimer(directoryTimer) end
        directoryTimer = nil
        if responses == 0 then
            notice = "No stations replied. Use Refresh."
        elseif #options == 0 then
            notice = "No online players reported."
        elseif next(pending) then
            notice = "Some stations did not reply."
        else
            notice = ""
        end
        pending = nil
    end

    local function refresh()
        if directoryTimer then os.cancelTimer(directoryTimer) end
        directoryTimer = nil
        notice = "Loading players..."
        roster, responses = {}, 0
        local count
        pending, count = contactHosts({action = "players"})
        if count == 0 then
            finishDirectory()
            notice = "No MineTaxi stations found."
        else
            directoryTimer = os.startTimer(10)
        end
    end

    local function request(action)
        if not dropdown.selected then
            notice = "Select a player."
            return
        end
        if action ~= "pickup" and dropdown.selected:lower() == config.username:lower() then
            notice = "Select another player for this shortcut."
            return
        end
        local point
        if action == "pickup" then
            local x, y, z = coords:match("^%s*(%S+)%s+(%S+)%s+(%S+)%s*$")
            point = common.point(x, y, z)
            if not point then
                notice = "Enter block X Y Z."
                return
            end
        end
        trip = {action = action, player = dropdown.selected, destination = point}
        obsi.quit()
    end

    local function button(text, x, row, width, callback, background)
        local screenWidth, screenHeight = graphics.getSize()
        local pixelWidth, pixelHeight = graphics.getPixelSize()
        local sx, sy = pixelWidth / screenWidth, pixelHeight / screenHeight
        local widget = ui.button(text, colors.white, background or colors.blue,
            (x - 1) * sx + 1, (row - 1) * sy + 1, width * sx, sy, callback)
        buttons[#buttons + 1] = widget
        widget:draw()
    end

    function obsi.load()
        graphics.setRenderer("pixelbox")
        refresh()
    end

    function obsi.draw()
        local width, height = graphics.getSize()
        buttons = {}
        graphics.setBackgroundColor(colors.black)
        if width < 22 or height < 15 then
            graphics.write("Need 22 x 15", 2, 2, colors.white, colors.black)
            return
        end
        local pixelWidth, pixelHeight = graphics.getPixelSize()
        local sx, sy = pixelWidth / width, pixelHeight / height
        if not dropdown then
            dropdown = ui.dropdown("Select player", colors.white, colors.gray,
                sx + 1, sy * 3 + 1, (width - 2) * sx, sy, options or {}, nil,
                {maxVisible = 6, optionColor = colors.gray, selectedColor = colors.blue})
        else
            dropdown.width = (width - 2) * sx
        end

        graphics.write("MineTaxi", 2, 1, colors.cyan, colors.black)
        graphics.write("Player", 2, 3, colors.white, colors.black)
        button("Refresh", width - 8, 3, 8, refresh, colors.gray)
        graphics.write("Destination X Y Z", 2, 6, colors.white, colors.black)
        local visible = coords:sub(-(width - 4))
        graphics.write((" " .. visible):sub(1, width - 2) .. string.rep(" ", width - 3 - #visible),
            2, 7, colors.white, colors.gray)
        button("Request ride", 2, 9, width - 2, function() request("pickup") end)
        button("Teleport to me", 2, 11, width - 2, function() request("to-me") end)
        button("Teleport to them", 2, 12, width - 2, function() request("to-them") end)
        local lineWidth = width - 2
        graphics.write(notice:sub(1, lineWidth), 2, 14, colors.lightGray, colors.black)
        graphics.write(notice:sub(lineWidth + 1, lineWidth * 2), 2, 15, colors.lightGray, colors.black)
        dropdown:draw()
    end

    function obsi.onMousePress(x, y, mouse)
        if mouse ~= 1 or not dropdown then return end
        if dropdown:handleTouch(x, y, mouse, "character") then return end
        for _, widget in ipairs(buttons) do
            if widget:handleTouch(x, y, mouse, "character") then return end
        end
    end

    function obsi.onKeyPress(key)
        if key == keys.q then obsi.quit()
        elseif key == keys.backspace then coords = coords:sub(1, -2)
        elseif key == keys.enter or key == keys.numPadEnter then
            if dropdown then request("pickup") end
        elseif key == keys.escape and dropdown then dropdown:setExpanded(false) end
    end

    function obsi.onEvent(event)
        local kind = event[1]
        if kind == "rednet_message" and event[4] == common.protocol and pending then
            local station = pending[event[2]]
            if not station then return end
            local reply = station.channel.receive(event[2], event[3], station.requestID)
            if not reply or type(reply.players) ~= "table" then return end
            local page, pages = reply.page or 1, reply.pages or 1
            if type(page) ~= "number" or type(pages) ~= "number"
                or page % 1 ~= 0 or pages % 1 ~= 0 or page < 1 or page > pages
                or (station.expectedPages and station.expectedPages ~= pages) then return end
            station.pages = station.pages or {}
            if station.pages[page] then return end
            station.expectedPages = pages
            station.pages[page] = reply.players
            station.receivedPages = (station.receivedPages or 0) + 1
            if station.receivedPages == pages then
                for index = 1, pages do
                    for _, name in pairs(station.pages[index]) do
                        if type(name) == "string" and name ~= "" then
                            roster[name:lower()] = roster[name:lower()] or name
                        end
                    end
                end
                responses = responses + 1
                pending[event[2]] = nil
                if not next(pending) then finishDirectory() end
            end
        elseif kind == "timer" and event[2] == directoryTimer then
            finishDirectory()
        elseif kind == "mouse_scroll" and dropdown then
            dropdown:handleScroll(event[2], event[3], event[4], "character")
        elseif (kind == "char" or kind == "paste") and event[2]:match("^[%d%-%s]+$") then
            coords = (coords .. event[2]):sub(1, 40)
        end
    end

    local ok, reason = pcall(obsi.init)
    if directoryTimer then os.cancelTimer(directoryTimer) end
    if not ok then error(reason, 0) end
    return trip
end

if command == "status" then
    local replies = 0
    queryHosts({action = "status"}, function(id, reply)
        if type(reply.message) ~= "string" then return false end
        local suffix = type(reply.dimension) == "string" and (" (" .. reply.dimension .. ")") or ""
        print(("Station %d%s: %s"):format(id, suffix, reply.message))
        replies = replies + 1
        return true
    end)
    if replies == 0 then printError("No MineTaxi stations replied.") end
    return
end

local trip = selectTrip()
if not trip then return end
print("Finding a station for this ride...")
local chosen, issue, sameDimensionIssue
queryHosts({action = "route", ride = trip.action, player = trip.player, destination = trip.destination},
    function(id, reply)
        if reply.ready == true then
            if not chosen or id < chosen then chosen = id end
        elseif type(reply.message) == "string" then
            if not issue then issue = reply.message end
            if reply.inDimension and not sameDimensionIssue then sameDimensionIssue = reply.message end
        end
        return true
    end)
if not chosen then
    printError(sameDimensionIssue or issue or "No MineTaxi station can serve this ride.")
    return
end

trip.username = config.username
local channel = channelFor(chosen)
local requestID = channel.send(trip)
local expires = os.epoch("utc") + 12000
print(("Requesting pickup from station %d..."):format(chosen))

while true do
    local remaining = (expires - os.epoch("utc")) / 1000
    if remaining <= 0 then break end
    local sender, packet = rednet.receive(common.protocol, remaining)
    if not sender then break end
    local reply = channel.receive(sender, packet, requestID)
    if reply and type(reply.message) == "string" then
        print(reply.message)
        if reply.done then return end
        expires = os.epoch("utc") + 105000
    end
end
printError("No further reply. Use minetaxi status before retrying.")
