-- Homebrew GM 1.0.0
-- Copyright (C) 2026 HomebrewGM contributors
-- GPL-2.0-or-later. See LICENSE.txt.

HomebrewGM = HomebrewGM or {}
local HGM = HomebrewGM

local PREFIX = "HGM"
local PROTOCOL = "2"
local SEPARATOR = "~"

HGM.bridge = HGM.bridge or {
    connected = false,
    protocol = nil,
    server = nil,
    lastHello = 0,
    lastPing = 0,
    sequence = 0,
    players = {},
    bots = {},
    commands = {},
    playerRequest = nil,
    botRequest = nil,
    commandRequest = nil,
}

local function trim(value)
    return (string.gsub(string.gsub(value or "", "^%s+", ""), "%s+$", ""))
end

local function encode(value)
    return (tostring(value or ""):gsub("([%%~\r\n])", function(character)
        return string.format("%%%02X", string.byte(character))
    end))
end

local function decode(value)
    return (tostring(value or ""):gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16) or 0)
    end))
end

local function split(value)
    local fields = {}
    local start = 1
    value = value or ""
    while true do
        local position = string.find(value, SEPARATOR, start, true)
        if not position then
            table.insert(fields, string.sub(value, start))
            return fields
        end
        table.insert(fields, string.sub(value, start, position - 1))
        start = position + 1
    end
end

local function nextToken(kind)
    HGM.bridge.sequence = (HGM.bridge.sequence or 0) + 1
    return tostring(math.floor((GetTime() or 0) * 1000)) .. "-" .. (kind or "request") .. "-" .. HGM.bridge.sequence
end

local function bridgeChat(message)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99Homebrew GM:|r " .. message)
    end
end

function HGM:BridgeSend(opcode, payload)
    if type(SendAddonMessage) ~= "function" then return false end
    local player = UnitName("player")
    if not player or player == "" then return false end

    local message = trim(opcode)
    if payload and payload ~= "" then
        message = message .. SEPARATOR .. payload
    end
    SendAddonMessage(PREFIX, message, "WHISPER", player)
    return true
end

function HGM:BridgeStart()
    self.bridge.connected = false
    self.bridge.lastHello = GetTime() or 0
    self:BridgeSend("HELLO", PROTOCOL)
end

function HGM:BridgeTick()
    local now = GetTime() or 0
    if not self.bridge.connected then
        if now - (self.bridge.lastHello or 0) >= 5 then
            self.bridge.lastHello = now
            self:BridgeSend("HELLO", PROTOCOL)
        end
        return
    end

    if now - (self.bridge.lastPing or 0) >= 30 then
        self.bridge.lastPing = now
        self:BridgeSend("PING", tostring(math.floor(now * 1000)))
    end
end

function HGM:RequestPlayers()
    if not self.bridge.connected then
        bridgeChat("The GM server bridge is not connected yet.")
        return false
    end
    local token = nextToken("players")
    self.bridge.playerRequest = { token = token, players = {} }
    self:BridgeSend("GET", "PLAYERS" .. SEPARATOR .. encode(token))
    if self.SetStatus then self:SetStatus("Refreshing online players...") end
    return true
end

function HGM:RequestBots()
    if not self.bridge.connected then
        bridgeChat("The GM server bridge is not connected yet.")
        return false
    end
    if tonumber(self.bridge.protocol or "0") < 2 then
        local message = "Bot observation requires HomebrewGM server bridge protocol 2; this worldserver is still running protocol " .. (self.bridge.protocol or "unknown") .. "."
        bridgeChat(message)
        if self.SetStatus then self:SetStatus(message) end
        return false
    end
    local token = nextToken("bots")
    self.bridge.botRequest = { token = token, bots = {} }
    self:BridgeSend("GET", "BOTS" .. SEPARATOR .. encode(token))
    if self.SetStatus then self:SetStatus("Refreshing online bots...") end
    return true
end

function HGM:RequestPlayerDetail(name)
    if not self.bridge.connected or not name or name == "" then return false end
    local token = nextToken("player")
    self:BridgeSend("GET", "PLAYER" .. SEPARATOR .. encode(token) .. SEPARATOR .. encode(name))
    return true
end

function HGM:RequestCommands()
    if not self.bridge.connected then
        bridgeChat("The GM server bridge is not connected yet.")
        return false
    end
    local token = nextToken("commands")
    self.bridge.commandRequest = { token = token, commands = {} }
    self:BridgeSend("GET", "COMMANDS" .. SEPARATOR .. encode(token))
    if self.SetStatus then self:SetStatus("Loading your RBAC-filtered GM command catalog...") end
    return true
end

function HGM:RunPlayerAction(action, playerName, value)
    local targetless = action == "STOP_OBSERVE"
    if not self.bridge.connected or (not targetless and (not playerName or playerName == "")) then
        bridgeChat("Select an online managed player first.")
        return false
    end
    local token = nextToken("action")
    local payload = encode(token) .. SEPARATOR .. encode(action) .. SEPARATOR .. encode(playerName) .. SEPARATOR .. encode(value or "")
    self:BridgeSend("RUN", payload)
    return true
end

local function parsePlayer(fields, botRow)
    local player = {
        token = decode(fields[1]),
        guid = tonumber(fields[2] or "0") or 0,
        name = decode(fields[3]),
        level = tonumber(fields[4] or "0") or 0,
        classId = tonumber(fields[5] or "0") or 0,
        raceId = tonumber(fields[6] or "0") or 0,
        zoneId = tonumber(fields[7] or "0") or 0,
        mapId = tonumber(fields[8] or "0") or 0,
        alive = fields[9] == "1",
        combat = fields[10] == "1",
        gm = fields[11] == "1",
        grouped = fields[12] == "1",
        latency = tonumber(fields[13] or "0") or 0,
        accountId = tonumber(fields[14] or "0") or 0,
        zoneName = decode(fields[15]),
        health = tonumber(fields[16] or "0") or nil,
        maxHealth = tonumber(fields[17] or "0") or nil,
        power = tonumber(fields[18] or "0") or nil,
        maxPower = tonumber(fields[19] or "0") or nil,
        money = tonumber(fields[20] or "0") or nil,
        itemLevel = tonumber(fields[21] or "0") or nil,
    }
    if botRow then
        player.autonomy = decode(fields[16])
    elseif fields[22] then
        player.autonomy = decode(fields[22])
    end
    return player
end

function HGM:BridgeOnAddonMessage(prefix, message)
    if prefix ~= PREFIX then return false end

    local fields = split(message or "")
    local opcode = string.upper(trim(table.remove(fields, 1) or ""))

    if opcode == "HELLO_ACK" then
        self.bridge.connected = true
        self.bridge.protocol = decode(fields[1])
        self.bridge.server = decode(fields[2])
        self.bridge.lastPing = GetTime() or 0
        bridgeChat("server bridge connected (protocol " .. (self.bridge.protocol or "?") .. ").")
        if tonumber(self.bridge.protocol or "0") < 2 then
            bridgeChat("Bot listing and observation will remain disabled until the server bridge is upgraded to protocol 2.")
        end
        if self.UpdateBridgeStatus then self:UpdateBridgeStatus() end
        self:RequestPlayers()
        return true
    elseif opcode == "PONG" then
        self.bridge.connected = true
        self.bridge.lastPing = GetTime() or 0
        return true
    elseif opcode == "PLAYERS_BEGIN" then
        local token = decode(fields[1])
        self.bridge.playerRequest = { token = token, players = {} }
        return true
    elseif opcode == "PLAYER" then
        local player = parsePlayer(fields)
        local request = self.bridge.playerRequest
        if request and request.token == player.token then
            table.insert(request.players, player)
        end
        return true
    elseif opcode == "PLAYERS_END" then
        local token = decode(fields[1])
        local request = self.bridge.playerRequest
        if request and request.token == token then
            table.sort(request.players, function(left, right) return string.lower(left.name) < string.lower(right.name) end)
            self.bridge.players = request.players
            self.bridge.playerRequest = nil
            if self.FilterPlayers then self:FilterPlayers() elseif self.UpdatePlayerRows then self:UpdatePlayerRows() end
            if self.SetStatus then self:SetStatus("Online player list refreshed: " .. #self.bridge.players .. " human player(s).") end
        end
        return true
    elseif opcode == "BOTS_BEGIN" then
        local token = decode(fields[1])
        self.bridge.botRequest = { token = token, bots = {} }
        return true
    elseif opcode == "BOT" then
        local bot = parsePlayer(fields, true)
        bot.isBot = true
        local request = self.bridge.botRequest
        if request and request.token == bot.token then
            table.insert(request.bots, bot)
        end
        return true
    elseif opcode == "BOTS_END" then
        local token = decode(fields[1])
        local request = self.bridge.botRequest
        if request and request.token == token then
            table.sort(request.bots, function(left, right) return string.lower(left.name) < string.lower(right.name) end)
            self.bridge.bots = request.bots
            self.bridge.botRequest = nil
            if self.playerMode == "bots" then
                if self.FilterPlayers then self:FilterPlayers() elseif self.UpdatePlayerRows then self:UpdatePlayerRows() end
                if self.SetStatus then self:SetStatus("Online bot list refreshed: " .. #self.bridge.bots .. " bot(s).") end
            end
        end
        return true
    elseif opcode == "DETAIL" then
        local detail = parsePlayer(fields)
        for _, bot in ipairs(self.bridge.bots or {}) do
            if string.lower(bot.name or "") == string.lower(detail.name or "") then
                detail.isBot = true
                if not detail.autonomy or detail.autonomy == "" then
                    detail.autonomy = bot.autonomy
                end
                break
            end
        end
        self.managedPlayer = detail
        if self.UpdateManagedPlayer then self:UpdateManagedPlayer() end
        if self.UpdatePlayerRows then self:UpdatePlayerRows() end
        return true
    elseif opcode == "COMMANDS_BEGIN" then
        local token = decode(fields[1])
        self.bridge.commandRequest = { token = token, commands = {} }
        return true
    elseif opcode == "COMMAND" then
        local token = decode(fields[1])
        local request = self.bridge.commandRequest
        if request and request.token == token then
            table.insert(request.commands, decode(fields[2]))
        end
        return true
    elseif opcode == "COMMANDS_END" then
        local token = decode(fields[1])
        local request = self.bridge.commandRequest
        if request and request.token == token then
            table.sort(request.commands)
            self.bridge.commands = request.commands
            self.bridge.commandRequest = nil
            if self.FilterCommands then self:FilterCommands() end
            if self.SetStatus then self:SetStatus("Command catalog loaded: " .. #self.bridge.commands .. " RBAC-visible entries.") end
        end
        return true
    elseif opcode == "ACTION_ACK" then
        local success = fields[2] == "1"
        local messageText = decode(fields[4])
        bridgeChat((success and "|cff66ff66" or "|cffff6666") .. messageText .. "|r")
        if self.SetStatus then self:SetStatus(messageText) end
        if self.managedPlayer and self.managedPlayer.name then
            self:RequestPlayerDetail(self.managedPlayer.name)
        end
        return true
    elseif opcode == "OBSERVE_ACK" then
        local success = fields[2] == "1"
        local messageText = decode(fields[4])
        bridgeChat((success and "|cff66ff66" or "|cffff6666") .. messageText .. "|r")
        if self.SetStatus then self:SetStatus(messageText) end
        return true
    elseif opcode == "ERROR" then
        local code = decode(fields[2])
        local messageText = decode(fields[3])
        bridgeChat("|cffff6666" .. (code ~= "" and (code .. ": ") or "") .. messageText .. "|r")
        if self.SetStatus then self:SetStatus(messageText) end
        return true
    end

    return false
end
