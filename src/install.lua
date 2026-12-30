local root = "/minetaxi"
local stage = "/.minetaxi-install"
local backup = "/.minetaxi-install-backup"
local program = root .. "/" .. role .. ".lua"
local command = role == "host" and "minetaxi-host" or "minetaxi"
local startup = "/startup/" .. command .. ".lua"

local dependencyURLs = {}
if role == "client" then
    dependencyURLs["obsi.lua"] =
        "https://github.com/simadude/obsi2/releases/download/v2.2.0/obsi-minified.lua"
    dependencyURLs["simpleConcepts.lua"] =
        "https://raw.githubusercontent.com/TheStraying11/simpleConcepts/cc86f705ecf6b0c0c4043425eae112170bc9e708/simpleConcepts.lua"
end

local function download(name, url)
    assert(http and http.get, "Enable the HTTP API to install MineTaxi.")
    print("Downloading " .. name)
    local response, reason = http.get(url, nil, true)
    if not response then error("Could not download " .. name .. ": " .. tostring(reason), 0) end
    local contents = response.readAll()
    response.close()
    assert(load(contents, "@" .. name, "t", {}))
    return contents
end

local function writeFile(path, contents)
    local file = assert(fs.open(path, "wb"))
    file.write(contents)
    file.close()
end

local function checkExisting(path)
    local message = "This installer cannot replace an encrypted MineTaxi installation."
    for _, name in ipairs({"key.json", "ccCrypt.lua", "chacha.lua", "sha256.lua"}) do
        assert(not fs.exists(path .. "/" .. name), message)
    end
    local configPath = path .. "/credentials.json"
    if fs.exists(configPath) then
        local file = assert(fs.open(configPath, "r"))
        local contents = file.readAll()
        file.close()
        local config = textutils.unserialiseJSON(contents)
        assert(type(config) == "table", "Invalid MineTaxi credentials.json.")
        assert(config.key == nil, message)
    end
end

checkExisting("/drone-pickup")
checkExisting(root)
checkExisting(backup)
if fs.exists(backup) and not fs.exists(root) then
    fs.move(backup, root)
end
assert(not fs.exists(stage) and not fs.exists(backup),
    "A previous installation left files under /.minetaxi-install or /.minetaxi-install-backup.")
assert(not fs.exists(root) or fs.isDir(root), "/minetaxi must be a directory.")
local otherRole = role == "host" and "client" or "host"
assert(not fs.exists(root .. "/" .. otherRole .. ".lua"),
    "MineTaxi's host and client each need their own computer.")
if role == "host" then
    assert(not _G.mineTaxiRunning, "Stop the MineTaxi host before updating it.")
end

for name, url in pairs(dependencyURLs) do
    files[name] = download(name, url)
end

local oldInstall = fs.exists(root)
local ok, reason = pcall(function()
    if oldInstall then
        fs.copy(root, stage)
    else
        fs.makeDir(stage)
    end
    for name, contents in pairs(files) do
        writeFile(stage .. "/" .. name, contents)
    end
    if oldInstall then fs.move(root, backup) end
    fs.move(stage, root)
end)
if not ok then
    if fs.exists(backup) and not fs.exists(root) then fs.move(backup, root) end
    if fs.exists(stage) then fs.delete(stage) end
    error(reason, 0)
end
if oldInstall then fs.delete(backup) end

local autoStart = not fs.exists("/startup") or fs.isDir("/startup")
if autoStart then
    fs.makeDir("/startup")
    local entry = ('shell.setAlias(%q, %q)\n'):format(command, program)
    if role == "host" then
        entry = entry .. [[
if not _G.mineTaxiRunning then
    if shell.openTab then
        shell.openTab("/minetaxi/host.lua", "serve")
    else
        print("Run minetaxi-host serve to start MineTaxi.")
    end
end
]]
    end
    writeFile(startup, entry)
else
    print("/startup is already a file. After reboot, run " .. program .. " directly.")
end

shell.setAlias(command, program)
if role == "client" and not fs.exists(root .. "/credentials.json") and not shell.execute(program, "setup") then
    print("Resume setup with minetaxi setup.")
    return
end
if role == "host" and autoStart then shell.execute(startup) end
if role == "host" and not autoStart then print("Run " .. command .. " serve to start MineTaxi.") end
if role == "client" then print("Run minetaxi to open MineTaxi.") end
