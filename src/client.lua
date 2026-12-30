unpack = unpack or table.unpack
local common = require("common")

local command = ...
if command == "setup" then return common.setup("Host") end
if command and command ~= "status" then
    print("Use minetaxi to select a player, or minetaxi status.")
    return
end

local config = common.credentials()
common.openModem()
local channel = common.channel(config.key, config.peer)
local function send(action, player, destination)
    return channel.send({
        username = config.username,
        action = action,
        player = player,
        destination = destination,
    })
end

local function selectTrip()
    local obsi = require("obsi")
    local graphics = obsi.graphics
    local ui = require("simpleConcepts").ui
    local dropdown, options, trip
    local buttons = {}
    local coords = ""
    local notice = "Loading players..."
    local directoryRequest, directoryTimer
    local rosterPages, expectedPages, receivedPages

    local function refresh()
        if directoryTimer then os.cancelTimer(directoryTimer) end
        notice = "Loading players..."
        rosterPages, expectedPages, receivedPages = {}, nil, 0
        directoryRequest = send("players")
        directoryTimer = os.startTimer(10)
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
        if kind == "rednet_message" and event[4] == common.protocol and directoryRequest then
            local reply = channel.receive(event[2], event[3], directoryRequest)
            if reply and type(reply.players) == "table" then
                local page, pages = reply.page or 1, reply.pages or 1
                if type(page) ~= "number" or type(pages) ~= "number"
                    or page % 1 ~= 0 or pages % 1 ~= 0 or page < 1 or page > pages
                    or (expectedPages and expectedPages ~= pages) or rosterPages[page] then return end
                expectedPages = pages
                rosterPages[page] = reply.players
                receivedPages = receivedPages + 1
                if receivedPages == expectedPages then
                    options = {}
                    for index = 1, expectedPages do
                        local entries = rosterPages[index]
                        for offset = 1, #entries do options[#options + 1] = entries[offset] end
                    end
                    if dropdown then dropdown:setOptions(options) end
                    os.cancelTimer(directoryTimer)
                    directoryRequest, directoryTimer = nil, nil
                    notice = #options == 0 and "No online players reported." or ""
                end
            end
        elseif kind == "timer" and event[2] == directoryTimer then
            directoryRequest, directoryTimer = nil, nil
            notice = "No reply. Use Refresh."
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

local request = command == "status" and {action = "status"} or selectTrip()
if not request then return end
local requestID = send(request.action, request.player, request.destination)
local expires = os.epoch("utc") + 12000
if request.action ~= "status" then print("Requesting pickup...") end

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
if request.action ~= "status" then
    printError("No further reply. Use minetaxi status before retrying.")
else
    printError("No authenticated status reply from Drone Computer.")
end
