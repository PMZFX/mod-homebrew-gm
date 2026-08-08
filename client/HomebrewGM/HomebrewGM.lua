-- Homebrew GM 1.0.1
-- Copyright (C) 2026 PMZFX contributors
-- GPL-2.0-or-later. See LICENSE.txt.

HomebrewGM = HomebrewGM or {}
local HGM = HomebrewGM

local PAGE_SIZE = 12
local PLAYER_PAGE_SIZE = 11
local COMMAND_PAGE_SIZE = 12
local LOOKUP_WINDOW = 5

local CLASS_NAMES = {
    [1] = "Warrior", [2] = "Paladin", [3] = "Hunter", [4] = "Rogue",
    [5] = "Priest", [6] = "Death Knight", [7] = "Shaman", [8] = "Mage",
    [9] = "Warlock", [11] = "Druid",
}

HGM.itemResults = {}
HGM.teleResults = {}
HGM.spellResults = {}
HGM.itemSeen = {}
HGM.teleSeen = {}
HGM.spellSeen = {}
HGM.itemPage = 1
HGM.telePage = 1
HGM.spellPage = 1
HGM.lookupMode = nil
HGM.lookupDeadline = 0
HGM.selectedItem = nil
HGM.selectedTele = nil
HGM.selectedSpell = nil
HGM.selectedRecovery = nil
HGM.itemSort = "level"
HGM.playerPage = 1
HGM.commandPage = 1
HGM.filteredPlayers = {}
HGM.filteredCommands = {}
HGM.managedPlayer = nil
HGM.playerMode = HGM.playerMode or "humans"

local function trim(value)
    return (string.gsub(string.gsub(value or "", "^%s+", ""), "%s+$", ""))
end

local function chat(message)
    DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99Homebrew GM:|r " .. message)
end

local function command(text)
    SendChatMessage(text, "SAY")
end

local function playerTarget()
    if UnitExists("target") and UnitIsPlayer("target") then
        return UnitName("target")
    end
    return nil
end

local function makeButton(parent, text, width, height)
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetWidth(width)
    button:SetHeight(height or 24)
    button:SetText(text)
    return button
end

local function makeEditBox(parent, width, height)
    local edit = CreateFrame("EditBox", nil, parent)
    edit:SetWidth(width)
    edit:SetHeight(height or 24)
    edit:SetAutoFocus(false)
    edit:SetFontObject(ChatFontNormal)
    edit:SetTextInsets(7, 7, 1, 0)
    edit:SetTextColor(1, 1, 1)
    edit:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true,
        tileSize = 16,
        edgeSize = 10,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    edit:SetBackdropColor(0.04, 0.04, 0.04, 0.95)
    edit:SetBackdropBorderColor(0.55, 0.55, 0.55, 1)
    return edit
end

local function makeLabel(parent, text, size)
    local label = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetText(text or "")
    if size then
        local font, _, flags = label:GetFont()
        label:SetFont(font, size, flags)
    end
    return label
end

local function makeCatalogRow(parent, width, height, alternate)
    local row = CreateFrame("Button", nil, parent)
    row:SetWidth(width)
    row:SetHeight(height)

    local background = row:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints(row)
    if alternate then
        background:SetTexture(0.10, 0.10, 0.10, 0.72)
    else
        background:SetTexture(0.04, 0.04, 0.04, 0.72)
    end

    local selection = row:CreateTexture(nil, "ARTWORK")
    selection:SetAllPoints(row)
    selection:SetTexture(0.10, 0.62, 0.34, 0.30)
    selection:Hide()
    row.selection = selection

    local highlight = row:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints(row)
    highlight:SetTexture(1.00, 0.82, 0.20, 0.16)

    local primary = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    primary:SetPoint("LEFT", 8, 0)
    primary:SetWidth(190)
    primary:SetHeight(height - 2)
    primary:SetJustifyH("LEFT")
    row.primary = primary

    local secondary = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    secondary:SetPoint("RIGHT", -8, 0)
    secondary:SetWidth(width - 214)
    secondary:SetHeight(height - 2)
    secondary:SetJustifyH("RIGHT")
    secondary:SetTextColor(0.64, 0.67, 0.70)
    row.secondary = secondary

    return row
end

StaticPopupDialogs["HOMEBREWGM_CONFIRM"] = {
    text = "%s",
    button1 = ACCEPT,
    button2 = CANCEL,
    OnAccept = function(_, data)
        if not data then return end
        if data.verifyTarget and playerTarget() ~= data.expectedTarget then
            local expected = data.expectedTarget or "no player target"
            chat("Target changed; action cancelled. Restore " .. expected .. " and try again.")
            return
        end
        command(data.command)
        chat(data.success)
    end,
    timeout = 0,
    whileDead = 1,
    hideOnEscape = 1,
    preferredIndex = 3,
}

StaticPopupDialogs["HOMEBREWGM_ACTION_CONFIRM"] = {
    text = "%s",
    button1 = ACCEPT,
    button2 = CANCEL,
    OnAccept = function(_, data)
        if data and data.action and data.player then
            HGM:RunPlayerAction(data.action, data.player, data.value)
        end
    end,
    timeout = 0,
    whileDead = 1,
    hideOnEscape = 1,
    preferredIndex = 3,
}

function HGM:Confirm(text, cmd, success, expectedTarget, verifyTarget)
    StaticPopup_Show("HOMEBREWGM_CONFIRM", text, nil, {
        command = cmd,
        success = success,
        expectedTarget = expectedTarget,
        verifyTarget = verifyTarget,
    })
end

function HGM:SetStatus(text)
    if self.status then
        self.status:SetText(text or "")
    end
end

function HGM:UpdateTarget()
    if not self.recipientLabel then return end
    local target = playerTarget()
    if target then
        self.recipientLabel:SetText("Item recipient: selected player |cffffffff" .. target .. "|r")
    else
        self.recipientLabel:SetText("Item recipient: |cffffffffself|r (no player selected)")
    end
end

function HGM:ShowTab(tab)
    if not self.itemPanel or not self.travelPanel or not self.playersPanel or not self.characterPanel or not self.spellsPanel or not self.commandsPanel then
        chat("The panel did not finish initializing. Run /reload; if this repeats, report the first Lua error shown.")
        return
    end
    self.activeTab = tab

    local panels = {
        players = self.playersPanel,
        character = self.characterPanel,
        spells = self.spellsPanel,
        items = self.itemPanel,
        travel = self.travelPanel,
        commands = self.commandsPanel,
    }
    local tabs = {
        players = self.playersTab,
        character = self.characterTab,
        spells = self.spellsTab,
        items = self.itemTab,
        travel = self.travelTab,
        commands = self.commandsTab,
    }

    for name, panel in pairs(panels) do
        if name == tab then panel:Show() else panel:Hide() end
    end
    for name, button in pairs(tabs) do
        if name == tab then button:Disable() else button:Enable() end
    end

    if tab == "players" and self.bridge and self.bridge.connected then
        if self.playerMode == "bots" and #self.bridge.bots == 0 then
            self:RequestBots()
        elseif self.playerMode ~= "bots" and #self.bridge.players == 0 then
            self:RequestPlayers()
        end
    elseif tab == "commands" and self.bridge and self.bridge.connected and #self.bridge.commands == 0 then
        self:RequestCommands()
    end
end

function HGM:Open(tab)
    if not self.uiReady then
        self:BuildUI()
    end
    if not self.uiReady or not self.frame then return end
    self:ShowTab(tab or self.activeTab or "players")
    self.frame:Show()
    self:UpdateTarget()
end

function HGM:Toggle()
    if not self.uiReady then
        self:BuildUI()
    end
    if not self.uiReady or not self.frame then return end
    if self.frame:IsShown() then
        self.frame:Hide()
    else
        self:Open()
    end
end

function HGM:SelectItem(id, name, link, openPanel)
    id = tonumber(id)
    if not id or id < 1 then return end

    local itemName, itemLink = GetItemInfo(id)
    self.selectedItem = {
        id = id,
        name = itemName or name or ("Item " .. id),
        link = itemLink or link,
    }
    if self.selectedItemLabel then
        local display = self.selectedItem.link or self.selectedItem.name
        self.selectedItemLabel:SetText("Selected: " .. display .. " |cffaaaaaa(ID " .. id .. ")|r")
    end
    if self.itemRows then
        self:UpdateItemRows()
    end
    if openPanel then
        self:Open("items")
    end
end

function HGM:SelectTele(id, name)
    id = tonumber(id)
    if not id or id < 1 then return end
    self.selectedTele = { id = id, name = name or ("Destination " .. id) }
    if self.selectedTeleLabel then
        self.selectedTeleLabel:SetText("Selected: |cffffffff" .. self.selectedTele.name .. "|r |cffaaaaaa(ID " .. id .. ")|r")
    end
end

function HGM:SelectSpell(id, name)
    id = tonumber(id)
    if not id or id < 1 then return end
    local spellName, spellRank, spellIcon = GetSpellInfo(id)
    self.selectedSpell = {
        id = id,
        name = spellName or name or ("Spell " .. id),
        rank = spellRank or "",
        icon = spellIcon,
    }
    if self.selectedSpellLabel then
        local rank = self.selectedSpell.rank ~= "" and (" " .. self.selectedSpell.rank) or ""
        self.selectedSpellLabel:SetText("Selected: |cffffffff" .. self.selectedSpell.name .. rank .. "|r |cffaaaaaa(ID " .. id .. ")|r")
    end
    if self.spellRows then self:UpdateSpellRows() end
end

function HGM:AddItemResult(id, name, link)
    id = tonumber(id)
    if not id or self.itemSeen[id] then return end
    self.itemSeen[id] = true
    table.insert(self.itemResults, { id = id, name = name or ("Item " .. id), link = link })
end

function HGM:AddTeleResult(id, name)
    id = tonumber(id)
    if not id or self.teleSeen[id] then return end
    self.teleSeen[id] = true
    table.insert(self.teleResults, { id = id, name = name or ("Destination " .. id) })
end

function HGM:AddSpellResult(id, name)
    id = tonumber(id)
    if not id or self.spellSeen[id] then return end
    self.spellSeen[id] = true
    table.insert(self.spellResults, { id = id, name = name or ("Spell " .. id) })
end

function HGM:SortItemResults()
    table.sort(self.itemResults, function(a, b)
        local aName, _, _, aLevel, aMinLevel = GetItemInfo(a.id)
        local bName, _, _, bLevel, bMinLevel = GetItemInfo(b.id)
        aName = string.lower(aName or a.name or "")
        bName = string.lower(bName or b.name or "")

        if self.itemSort == "name" then
            if aName == bName then return a.id < b.id end
            return aName < bName
        elseif self.itemSort == "id" then
            return a.id < b.id
        end

        aLevel, bLevel = aLevel or 0, bLevel or 0
        aMinLevel, bMinLevel = aMinLevel or 0, bMinLevel or 0
        if aLevel ~= bLevel then return aLevel > bLevel end
        if aMinLevel ~= bMinLevel then return aMinLevel > bMinLevel end
        if aName == bName then return a.id < b.id end
        return aName < bName
    end)
end

function HGM:CycleItemSort()
    if self.itemSort == "level" then
        self.itemSort = "name"
    elseif self.itemSort == "name" then
        self.itemSort = "id"
    else
        self.itemSort = "level"
    end
    self.itemPage = 1
    self:SortItemResults()
    self.itemSortButton:SetText("Sort: " .. (self.itemSort == "level" and "Item level" or (self.itemSort == "name" and "Name" or "ID")))
    self:UpdateItemRows()
end

function HGM:UpdateItemRows()
    local startIndex = (self.itemPage - 1) * PAGE_SIZE + 1
    for rowIndex = 1, PAGE_SIZE do
        local row = self.itemRows[rowIndex]
        local result = self.itemResults[startIndex + rowIndex - 1]
        if result then
            local itemName, itemLink, _, itemLevel, minLevel, itemType, itemSubType, _, _, itemTexture = GetItemInfo(result.id)
            result.link = itemLink or result.link
            row.result = result
            local details = "ID " .. result.id
            if itemLevel and itemLevel > 0 then details = details .. "   iLvl " .. itemLevel end
            if minLevel and minLevel > 0 then details = details .. "   Req " .. minLevel end
            if itemSubType and itemSubType ~= "" then
                details = details .. "   " .. itemSubType
            elseif itemType and itemType ~= "" then
                details = details .. "   " .. itemType
            end
            row.icon:SetTexture(itemTexture or "Interface\\Icons\\INV_Misc_QuestionMark")
            row.name:SetText(result.link or itemName or result.name)
            row.details:SetText(details)
            if self.selectedItem and self.selectedItem.id == result.id then
                row.selection:Show()
            else
                row.selection:Hide()
            end
            row:Show()
        else
            row.result = nil
            row:Hide()
        end
    end
    local pages = math.max(1, math.ceil(#self.itemResults / PAGE_SIZE))
    self.itemPageLabel:SetText("Page " .. self.itemPage .. " / " .. pages .. "   (" .. #self.itemResults .. " results)")
    if self.itemPage <= 1 then self.itemPrev:Disable() else self.itemPrev:Enable() end
    if self.itemPage >= pages then self.itemNext:Disable() else self.itemNext:Enable() end
end

function HGM:UpdateTeleRows()
    local startIndex = (self.telePage - 1) * PAGE_SIZE + 1
    for rowIndex = 1, PAGE_SIZE do
        local row = self.teleRows[rowIndex]
        local result = self.teleResults[startIndex + rowIndex - 1]
        if result then
            row.result = result
            row:SetText(result.id .. "  " .. result.name)
            row:Show()
        else
            row.result = nil
            row:Hide()
        end
    end
    local pages = math.max(1, math.ceil(#self.teleResults / PAGE_SIZE))
    self.telePageLabel:SetText("Page " .. self.telePage .. " / " .. pages .. "   (" .. #self.teleResults .. " results)")
    if self.telePage <= 1 then self.telePrev:Disable() else self.telePrev:Enable() end
    if self.telePage >= pages then self.teleNext:Disable() else self.teleNext:Enable() end
end

function HGM:UpdateSpellRows()
    if not self.spellRows then return end
    local pages = math.max(1, math.ceil(#self.spellResults / PAGE_SIZE))
    self.spellPage = math.min(math.max(1, self.spellPage or 1), pages)
    local startIndex = (self.spellPage - 1) * PAGE_SIZE + 1
    for rowIndex = 1, PAGE_SIZE do
        local row = self.spellRows[rowIndex]
        local result = self.spellResults[startIndex + rowIndex - 1]
        if result then
            local spellName, spellRank, spellIcon = GetSpellInfo(result.id)
            row.result = result
            row.icon:SetTexture(spellIcon or "Interface\\Icons\\INV_Misc_QuestionMark")
            row.name:SetText(spellName or result.name)
            row.details:SetText((spellRank and spellRank ~= "" and (spellRank .. "   ") or "") .. "ID " .. result.id)
            if self.selectedSpell and self.selectedSpell.id == result.id then row.selection:Show() else row.selection:Hide() end
            row:Show()
        else
            row.result = nil
            row:Hide()
        end
    end
    if self.spellPageLabel then self.spellPageLabel:SetText("Page " .. self.spellPage .. " / " .. pages .. "   (" .. #self.spellResults .. " results)") end
    if self.spellPrev then if self.spellPage <= 1 then self.spellPrev:Disable() else self.spellPrev:Enable() end end
    if self.spellNext then if self.spellPage >= pages then self.spellNext:Disable() else self.spellNext:Enable() end end
end

function HGM:LookupItems()
    local term = trim(self.itemSearch:GetText())
    if string.len(term) < 2 then
        chat("Enter at least two characters for an item search.")
        return
    end
    self.itemResults = {}
    self.itemSeen = {}
    self.itemPage = 1
    self.lookupMode = "items"
    self.lookupDeadline = GetTime() + LOOKUP_WINDOW
    self:UpdateItemRows()
    self:SetStatus("Searching the server item catalog for '" .. term .. "'...")
    command(".lookup item " .. term)
end

function HGM:LookupTeleports()
    local term = trim(self.teleSearch:GetText())
    if string.len(term) < 2 then
        chat("Enter at least two characters for a destination search.")
        return
    end
    self.teleResults = {}
    self.teleSeen = {}
    self.telePage = 1
    self.lookupMode = "teleports"
    self.lookupDeadline = GetTime() + LOOKUP_WINDOW
    self:UpdateTeleRows()
    self:SetStatus("Searching server destinations for '" .. term .. "'...")
    command(".lookup teleport " .. term)
end

function HGM:LookupSpells()
    local term = trim(self.spellSearch:GetText())
    if string.len(term) < 2 then
        chat("Enter at least two characters for a spell search.")
        return
    end
    self.spellResults = {}
    self.spellSeen = {}
    self.spellPage = 1
    self.lookupMode = "spells"
    self.lookupDeadline = GetTime() + LOOKUP_WINDOW
    self:UpdateSpellRows()
    self:SetStatus("Searching the server spell catalog for '" .. term .. "'...")
    command(".lookup spell " .. term)
end

function HGM:ParseSystemMessage(message)
    if self.recoveryCapture and string.find(message or "", "Player has no recoverable items", 1, true) then
        self.recoveryCapture = false
        if self.recoverySelection then self.recoverySelection:SetText("This player has no recoverable items.") end
    end
    local recoveryId, recoveryName, recoveryItemId, recoveryCount = string.match(
        message or "",
        "Recover id:%s*(%d+)%s*|%s*Item:%s*(.-)%s*%((%d+)%)%s*|%s*Count:%s*(%d+)"
    )
    if recoveryId and (self.recoveryCapture or not self.selectedRecovery) then
        self.recoveryCapture = false
        self.selectedRecovery = {
            id = tonumber(recoveryId),
            itemId = tonumber(recoveryItemId),
            count = tonumber(recoveryCount) or 1,
            name = trim(recoveryName),
        }
        if self.recoveryId then self.recoveryId:SetText(recoveryId) end
        if self.recoverySelection then
            self.recoverySelection:SetText("Selected recovery record |cffffffff#" .. recoveryId .. "|r: " .. trim(recoveryName) .. " x" .. recoveryCount .. " |cffaaaaaa(item " .. recoveryItemId .. ")|r")
        end
        self:SetStatus("Selected recovery record #" .. recoveryId .. ". The item-template ID is " .. recoveryItemId .. ".")
    end

    if not self.lookupMode or GetTime() > self.lookupDeadline then return end

    if self.lookupMode == "items" then
        local added = false
        for id, name in string.gmatch(message or "", "|Hitem:(%d+)[^|]*|h%[([^%]]+)%]|h") do
            self:AddItemResult(id, name)
            added = true
        end
        if added then
            self:SortItemResults()
            self:UpdateItemRows()
            self:SetStatus("Received " .. #self.itemResults .. " item results.")
        end
    elseif self.lookupMode == "teleports" then
        local added = false
        for id, name in string.gmatch(message or "", "|Htele:(%d+)|h%[([^%]]+)%]|h") do
            self:AddTeleResult(id, name)
            added = true
        end
        if added then
            self:UpdateTeleRows()
            self:SetStatus("Received " .. #self.teleResults .. " destination results.")
        end
    elseif self.lookupMode == "spells" then
        local added = false
        for id, name in string.gmatch(message or "", "|Hspell:(%d+)[^|]*|h%[([^%]]+)%]|h") do
            self:AddSpellResult(id, name)
            added = true
        end
        if added then
            table.sort(self.spellResults, function(left, right)
                local leftName = string.lower((GetSpellInfo(left.id)) or left.name or "")
                local rightName = string.lower((GetSpellInfo(right.id)) or right.name or "")
                if leftName == rightName then return left.id < right.id end
                return leftName < rightName
            end)
            self:UpdateSpellRows()
            self:SetStatus("Received " .. #self.spellResults .. " spell results.")
        end
    end
end

function HGM:LearnSelectedSpell(allRanks)
    if not self.selectedSpell then chat("Select a spell result or enter a direct spell ID first."); return end
    local action = allRanks and "LEARN_SPELL_RANKS" or "LEARN_SPELL"
    local wording = allRanks and "Learn this spell and every later rank?" or "Learn this exact spell rank?"
    self:RunManagedAction(action, tostring(self.selectedSpell.id), wording)
end

function HGM:UnlearnSelectedSpell()
    if not self.selectedSpell then chat("Select a spell result or enter a direct spell ID first."); return end
    self:RunManagedAction("UNLEARN_SPELL", tostring(self.selectedSpell.id), "Unlearn this exact spell rank? This may also remove dependent ranks.")
end

function HGM:GiveSelectedItem()
    if not self.selectedItem then
        chat("Select a search result, enter an item ID, or middle-click an AtlasLoot item first.")
        return
    end
    local quantity = tonumber(trim(self.quantity:GetText()))
    if not quantity or quantity < 1 or quantity > 200 or quantity ~= math.floor(quantity) then
        chat("Quantity must be a whole number from 1 through 200.")
        return
    end

    local target = playerTarget()
    local recipient = target or UnitName("player") or "self"
    local itemName = self.selectedItem.name or ("item " .. self.selectedItem.id)
    self:Confirm(
        "Give " .. quantity .. " x " .. itemName .. " (ID " .. self.selectedItem.id .. ") to " .. recipient .. "?",
        ".additem " .. self.selectedItem.id .. " " .. quantity,
        "Requested " .. quantity .. " x " .. itemName .. " for " .. recipient .. ".",
        target,
        true
    )
end

function HGM:Teleport(mode)
    if not self.selectedTele then
        chat("Select a destination first.")
        return
    end

    local destination = self.selectedTele.name
    if string.find(destination or "", "[%c]") then
        chat("That destination name contains invalid control characters.")
        return
    end
    if mode == "self" then
        self:Confirm(
            "Teleport yourself to " .. destination .. "?",
            ".teleport " .. destination,
            "Teleport requested: " .. destination .. "."
        )
        return
    end

    local target = playerTarget()
    if not target then
        chat("Select an online player before using target or group travel.")
        return
    end

    if mode == "target" then
        self:Confirm(
            "Teleport " .. target .. " to " .. destination .. "?",
            ".teleport name " .. target .. " " .. destination,
            "Teleport requested for " .. target .. ": " .. destination .. ".",
            target,
            true
        )
    else
        self:Confirm(
            "Teleport the entire group containing " .. target .. " to " .. destination .. "?",
            ".teleport group " .. destination,
            "Group teleport requested: " .. destination .. ".",
            target,
            true
        )
    end
end

function HGM:UpdateBridgeStatus()
    if not self.bridgeStatus then return end
    if self.bridge and self.bridge.connected then
        self.bridgeStatus:SetText("|cff66ff66Server bridge connected|r")
    else
        self.bridgeStatus:SetText("|cffffaa33Server bridge connecting...|r")
    end
end

function HGM:UpdateManagedPlayer()
    local player = self.managedPlayer
    if not player then
        if self.managedHeader then self.managedHeader:SetText("Managed player: |cffaaaaaanone|r") end
        if self.characterSummary then self.characterSummary:SetText("Choose a player from the Players tab or use its Target/Self button.") end
        return
    end

    local state = player.alive and "|cff66ff66Alive|r" or "|cffff6666Dead|r"
    if player.combat then state = state .. "  |cffffaa33In combat|r" end
    local className = CLASS_NAMES[player.classId] or ("Class " .. (player.classId or 0))
    local zone = player.zoneName and player.zoneName ~= "" and player.zoneName or ("Zone " .. (player.zoneId or 0))

    if self.managedHeader then
        local kind = player.isBot and " |cff66ccff[BOT]|r" or ""
        self.managedHeader:SetText("Managed: |cffffffff" .. player.name .. "|r" .. kind .. "  L" .. (player.level or 0) .. " " .. className .. "  " .. state)
    end
    if self.characterSummary then
        local detail = "|cffffffff" .. player.name .. "|r — Level " .. (player.level or 0) .. " " .. className .. " — " .. state .. "\n"
        detail = detail .. zone .. "  •  " .. (player.grouped and "Grouped" or "Solo") .. "  •  " .. (player.latency or 0) .. " ms"
        if player.health and player.maxHealth then
            detail = detail .. "\nHealth " .. player.health .. "/" .. player.maxHealth
            if player.power and player.maxPower then detail = detail .. "  •  Power " .. player.power .. "/" .. player.maxPower end
            if player.itemLevel then detail = detail .. "  •  Avg iLvl " .. player.itemLevel end
        end
        if player.autonomy and player.autonomy ~= "" then
            detail = detail .. "\n|cff66ccffAutonomy|r  " .. player.autonomy
        end
        self.characterSummary:SetText(detail)
    end
    if self.levelEdit then self.levelEdit:SetText(tostring(player.level or 1)) end
end

function HGM:CurrentPlayerSource()
    if self.playerMode == "bots" then
        return (self.bridge and self.bridge.bots) or {}
    end
    return (self.bridge and self.bridge.players) or {}
end

function HGM:SetPlayerMode(mode)
    if mode == "bots" and self.bridge and tonumber(self.bridge.protocol or "0") < 2 then
        local message = "Bot listing needs server bridge protocol 2; the running worldserver reports protocol " .. (self.bridge.protocol or "unknown") .. "."
        chat(message)
        self:SetStatus(message)
        return
    end
    self.playerMode = mode == "bots" and "bots" or "humans"
    self.playerPage = 1
    if self.playerSearch then self.playerSearch:SetText("") end
    self:FilterPlayers()
    if self.bridge and self.bridge.connected and self.playerMode == "bots" and #self.bridge.bots == 0 then
        self:RequestBots()
    end
end

function HGM:ObserveManagedBot()
    local player = self.managedPlayer
    if not player or not player.name or not player.isBot then
        chat("Choose an online bot from the Bots list first.")
        return
    end
    self:RunPlayerAction("OBSERVE", player.name)
    self:SetStatus("Moving to " .. player.name .. " and starting bindsight...")
end

function HGM:StopObservingBot()
    self:RunPlayerAction("STOP_OBSERVE", "")
end

function HGM:SetManagedPlayer(player)
    if not player or not player.name then return end
    self.managedPlayer = player
    self:UpdateManagedPlayer()
    self:UpdatePlayerRows()
    if self.bridge and self.bridge.connected then
        self:RequestPlayerDetail(player.name)
    end
end

function HGM:FilterPlayers()
    local term = self.playerSearch and string.lower(trim(self.playerSearch:GetText())) or ""
    self.filteredPlayers = {}
    for _, player in ipairs(self:CurrentPlayerSource()) do
        local searchable = string.lower((player.name or "") .. " " .. (player.zoneName or "") .. " " .. (CLASS_NAMES[player.classId] or ""))
        if term == "" or string.find(searchable, term, 1, true) then
            table.insert(self.filteredPlayers, player)
        end
    end
    self.playerPage = 1
    self:UpdatePlayerRows()
end

function HGM:UpdatePlayerRows()
    if not self.playerRows then return end
    if not self.filteredPlayers then self.filteredPlayers = {} end
    if self.playerSearch then
        local term = string.lower(trim(self.playerSearch:GetText()))
        local source = self:CurrentPlayerSource()
        if term == "" and #self.filteredPlayers ~= #source then
            self.filteredPlayers = {}
            for _, player in ipairs(source) do table.insert(self.filteredPlayers, player) end
        end
    end

    local pages = math.max(1, math.ceil(#self.filteredPlayers / PLAYER_PAGE_SIZE))
    self.playerPage = math.min(math.max(1, self.playerPage or 1), pages)
    local startIndex = (self.playerPage - 1) * PLAYER_PAGE_SIZE + 1

    for index = 1, PLAYER_PAGE_SIZE do
        local row = self.playerRows[index]
        local player = self.filteredPlayers[startIndex + index - 1]
        if player then
            row.player = player
            local className = CLASS_NAMES[player.classId] or ("Class " .. player.classId)
            local state = player.alive and "|cff66ff66Alive|r" or "|cffff6666Dead|r"
            if player.combat then state = state .. " |cffffaa33Combat|r" end
            row.primary:SetText(player.name .. "  |cffaaaaaaL" .. player.level .. " " .. className .. "|r")
            row.secondary:SetText(state .. "   " .. (player.zoneName or "Unknown"))
            if self.managedPlayer and string.lower(self.managedPlayer.name) == string.lower(player.name) then row.selection:Show() else row.selection:Hide() end
            row:Show()
        else
            row.player = nil
            row:Hide()
        end
    end

    local noun = self.playerMode == "bots" and "bots" or "players"
    if self.playerPageLabel then self.playerPageLabel:SetText("Page " .. self.playerPage .. " / " .. pages .. "   (" .. #self.filteredPlayers .. " " .. noun .. ")") end
    if self.playersTitle then self.playersTitle:SetText(self.playerMode == "bots" and "Online autonomous bots" or "Online human players") end
    if self.playerModeButton then self.playerModeButton:SetText(self.playerMode == "bots" and "Show people" or "Show bots") end
    if self.observeBotButton then
        if self.managedPlayer and self.managedPlayer.isBot then self.observeBotButton:Enable() else self.observeBotButton:Disable() end
    end
    if self.playerPrev then if self.playerPage <= 1 then self.playerPrev:Disable() else self.playerPrev:Enable() end end
    if self.playerNext then if self.playerPage >= pages then self.playerNext:Disable() else self.playerNext:Enable() end end
    self:UpdateBridgeStatus()
end

function HGM:RunManagedAction(action, value, confirmation)
    local player = self.managedPlayer
    if not player or not player.name then
        chat("Choose a managed player first.")
        return
    end

    if confirmation then
        StaticPopup_Show("HOMEBREWGM_ACTION_CONFIRM", confirmation .. "\n\nTarget: " .. player.name, nil, {
            action = action,
            player = player.name,
            value = value,
        })
    else
        self:RunPlayerAction(action, player.name, value)
    end
end

function HGM:BuildPlayersPanel(parent)
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetAllPoints(parent)
    self.playersPanel = panel

    self.playersTitle = makeLabel(panel, "Online human players")
    self.playersTitle:SetPoint("TOPLEFT", 18, -18)
    self.bridgeStatus = makeLabel(panel, "Server bridge connecting...")
    self.bridgeStatus:SetPoint("TOPRIGHT", -18, -18)

    self.playerSearch = makeEditBox(panel, 235)
    self.playerSearch:SetPoint("TOPLEFT", 18, -43)
    self.playerSearch:SetScript("OnTextChanged", function() HGM:FilterPlayers() end)

    local refresh = makeButton(panel, "Refresh", 76)
    refresh:SetPoint("LEFT", self.playerSearch, "RIGHT", 8, 0)
    refresh:SetScript("OnClick", function()
        if HGM.playerMode == "bots" then HGM:RequestBots() else HGM:RequestPlayers() end
    end)

    local target = makeButton(panel, "Use target", 92)
    target:SetPoint("LEFT", refresh, "RIGHT", 8, 0)
    target:SetScript("OnClick", function()
        if UnitExists("target") and UnitIsPlayer("target") then
            HGM:SetManagedPlayer({ name = UnitName("target"), level = UnitLevel("target"), classId = select(3, UnitClass("target")), alive = not UnitIsDeadOrGhost("target") })
        else
            chat("Select a player in the world first.")
        end
    end)

    local selfButton = makeButton(panel, "Self", 70)
    selfButton:SetPoint("LEFT", target, "RIGHT", 8, 0)
    selfButton:SetScript("OnClick", function()
        HGM:SetManagedPlayer({ name = UnitName("player"), level = UnitLevel("player"), classId = select(3, UnitClass("player")), alive = not UnitIsDeadOrGhost("player") })
    end)

    self.playerRows = {}
    for index = 1, PLAYER_PAGE_SIZE do
        local row = makeCatalogRow(panel, 515, 24, index % 2 == 0)
        row:SetPoint("TOPLEFT", 18, -80 - ((index - 1) * 26))
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row:SetScript("OnClick", function(button, mouseButton)
            if not button.player then return end
            HGM:SetManagedPlayer(button.player)
            if mouseButton == "RightButton" and button.player.isBot then HGM:ObserveManagedBot() end
        end)
        row:Hide()
        self.playerRows[index] = row
    end

    self.playerPrev = makeButton(panel, "<", 34)
    self.playerPrev:SetPoint("TOPLEFT", 18, -374)
    self.playerPrev:SetScript("OnClick", function() HGM.playerPage = math.max(1, HGM.playerPage - 1); HGM:UpdatePlayerRows() end)
    self.playerPageLabel = makeLabel(panel, "Page 1 / 1")
    self.playerPageLabel:SetPoint("LEFT", self.playerPrev, "RIGHT", 10, 0)
    self.playerNext = makeButton(panel, ">", 34)
    self.playerNext:SetPoint("LEFT", self.playerPageLabel, "RIGHT", 10, 0)
    self.playerNext:SetScript("OnClick", function()
        local pages = math.max(1, math.ceil(#HGM.filteredPlayers / PLAYER_PAGE_SIZE))
        HGM.playerPage = math.min(pages, HGM.playerPage + 1)
        HGM:UpdatePlayerRows()
    end)

    self.playerModeButton = makeButton(panel, "Show bots", 100)
    self.playerModeButton:SetPoint("TOPRIGHT", -18, -374)
    self.playerModeButton:SetScript("OnClick", function()
        HGM:SetPlayerMode(HGM.playerMode == "bots" and "humans" or "bots")
    end)

    self.observeBotButton = makeButton(panel, "Observe selected bot", 160, 28)
    self.observeBotButton:SetPoint("TOPLEFT", 18, -414)
    self.observeBotButton:SetScript("OnClick", function() HGM:ObserveManagedBot() end)
    self.observeBotButton:Disable()

    self.stopObserveButton = makeButton(panel, "Stop observing", 140, 28)
    self.stopObserveButton:SetPoint("LEFT", self.observeBotButton, "RIGHT", 8, 0)
    self.stopObserveButton:SetScript("OnClick", function() HGM:StopObservingBot() end)

    local note = makeLabel(panel, "Bots are listed separately. Observe moves your GM to the bot and starts bindsight; right-clicking a bot row is a shortcut.")
    note:SetPoint("TOPLEFT", 18, -454)
    note:SetWidth(515)
    note:SetJustifyH("LEFT")
    note:SetTextColor(0.7, 0.7, 0.7)
    self:UpdatePlayerRows()
end

function HGM:BuildCharacterPanel(parent)
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetAllPoints(parent)
    self.characterPanel = panel

    self.characterSummary = makeLabel(panel, "Choose a managed player from the Players tab.")
    self.characterSummary:SetPoint("TOPLEFT", 18, -18)
    self.characterSummary:SetWidth(515)
    self.characterSummary:SetHeight(65)
    self.characterSummary:SetJustifyH("LEFT")
    self.characterSummary:SetJustifyV("TOP")

    local progressLabel = makeLabel(panel, "Level and progression")
    progressLabel:SetPoint("TOPLEFT", 18, -90)
    self.levelEdit = makeEditBox(panel, 62, 27)
    self.levelEdit:SetPoint("TOPLEFT", 18, -116)
    self.levelEdit:SetText("1")

    local setLevel = makeButton(panel, "Set level", 88)
    setLevel:SetPoint("LEFT", self.levelEdit, "RIGHT", 8, 0)
    setLevel:SetScript("OnClick", function()
        local level = tonumber(trim(HGM.levelEdit:GetText()))
        if not level or level < 1 or level > 80 or level ~= math.floor(level) then chat("Level must be a whole number from 1 to 80."); return end
        HGM:RunManagedAction("SET_LEVEL", tostring(level), "Set this character to level " .. level .. "?")
    end)

    local minusOne = makeButton(panel, "-1", 48)
    minusOne:SetPoint("LEFT", setLevel, "RIGHT", 8, 0)
    minusOne:SetScript("OnClick", function() HGM:RunManagedAction("LEVEL_DELTA", "-1", "Reduce this character by one level?") end)
    local plusOne = makeButton(panel, "+1", 48)
    plusOne:SetPoint("LEFT", minusOne, "RIGHT", 6, 0)
    plusOne:SetScript("OnClick", function() HGM:RunManagedAction("LEVEL_DELTA", "1", "Increase this character by one level?") end)
    local plusFive = makeButton(panel, "+5", 48)
    plusFive:SetPoint("LEFT", plusOne, "RIGHT", 6, 0)
    plusFive:SetScript("OnClick", function() HGM:RunManagedAction("LEVEL_DELTA", "5", "Increase this character by five levels?") end)

    local stateLabel = makeLabel(panel, "Recovery and state")
    stateLabel:SetPoint("TOPLEFT", 18, -165)
    local heal = makeButton(panel, "Heal", 78, 28)
    heal:SetPoint("TOPLEFT", 18, -192)
    heal:SetScript("OnClick", function() HGM:RunManagedAction("HEAL") end)
    local revive = makeButton(panel, "Revive", 78, 28)
    revive:SetPoint("LEFT", heal, "RIGHT", 8, 0)
    revive:SetScript("OnClick", function() HGM:RunManagedAction("REVIVE") end)
    local combat = makeButton(panel, "Stop combat", 105, 28)
    combat:SetPoint("LEFT", revive, "RIGHT", 8, 0)
    combat:SetScript("OnClick", function() HGM:RunManagedAction("COMBAT_STOP") end)
    local repair = makeButton(panel, "Repair", 78, 28)
    repair:SetPoint("LEFT", combat, "RIGHT", 8, 0)
    repair:SetScript("OnClick", function() HGM:RunManagedAction("REPAIR") end)
    local save = makeButton(panel, "Save", 70, 28)
    save:SetPoint("LEFT", repair, "RIGHT", 8, 0)
    save:SetScript("OnClick", function() HGM:RunManagedAction("SAVE") end)

    local cooldowns = makeButton(panel, "Clear cooldowns", 135, 28)
    cooldowns:SetPoint("TOPLEFT", 18, -228)
    cooldowns:SetScript("OnClick", function() HGM:RunManagedAction("CLEAR_COOLDOWNS") end)

    local travelLabel = makeLabel(panel, "Player travel")
    travelLabel:SetPoint("TOPLEFT", 18, -275)
    local appear = makeButton(panel, "Appear at player", 145, 28)
    appear:SetPoint("TOPLEFT", 18, -302)
    appear:SetScript("OnClick", function() HGM:RunManagedAction("APPEAR", nil, "Teleport yourself to this player?") end)
    local summon = makeButton(panel, "Summon player", 135, 28)
    summon:SetPoint("LEFT", appear, "RIGHT", 10, 0)
    summon:SetScript("OnClick", function() HGM:RunManagedAction("SUMMON", nil, "Teleport this player to you?") end)

    local skillLabel = makeLabel(panel, "Skills and resets")
    skillLabel:SetPoint("TOPLEFT", 18, -350)
    local maxSkills = makeButton(panel, "Max level skills", 140, 28)
    maxSkills:SetPoint("TOPLEFT", 18, -377)
    maxSkills:SetScript("OnClick", function() HGM:RunManagedAction("MAX_SKILLS", nil, "Maximize all level-scaled skills?") end)
    local resetTalents = makeButton(panel, "Reset talents", 125, 28)
    resetTalents:SetPoint("LEFT", maxSkills, "RIGHT", 8, 0)
    resetTalents:SetScript("OnClick", function() HGM:RunManagedAction("RESET_TALENTS", nil, "Reset all talents for this character and their pet?") end)
    local resetSpells = makeButton(panel, "Manage spells...", 125, 28)
    resetSpells:SetPoint("LEFT", resetTalents, "RIGHT", 8, 0)
    resetSpells:SetScript("OnClick", function() HGM:ShowTab("spells") end)
    local resetStats = makeButton(panel, "Reset stats", 105, 28)
    resetStats:SetPoint("TOPLEFT", 18, -413)
    resetStats:SetScript("OnClick", function() HGM:RunManagedAction("RESET_STATS", nil, "Recalculate and reset this character's stats?") end)

    local note = makeLabel(panel, "Actions are allowlisted, checked against your AzerothCore RBAC permissions, and written to the server audit log.")
    note:SetPoint("TOPLEFT", 18, -456)
    note:SetWidth(515)
    note:SetJustifyH("LEFT")
    note:SetTextColor(0.7, 0.7, 0.7)

    local recoveryLabel = makeLabel(panel, "Deleted/vendor item recovery record ID (the first number)")
    recoveryLabel:SetPoint("TOPLEFT", 18, -500)
    self.recoveryId = makeEditBox(panel, 90, 27)
    self.recoveryId:SetPoint("TOPLEFT", 18, -527)
    local listRecovery = makeButton(panel, "List + select newest", 155, 28)
    listRecovery:SetPoint("LEFT", self.recoveryId, "RIGHT", 10, 0)
    listRecovery:SetScript("OnClick", function()
        if not HGM.managedPlayer or not HGM.managedPlayer.name then chat("Choose a managed player first."); return end
        HGM.selectedRecovery = nil
        HGM.recoveryCapture = true
        HGM.recoveryId:SetText("")
        HGM.recoverySelection:SetText("Waiting for the newest recovery record...")
        command(".item restore list " .. HGM.managedPlayer.name)
    end)
    local restoreItem = makeButton(panel, "Restore selected", 130, 28)
    restoreItem:SetPoint("LEFT", listRecovery, "RIGHT", 10, 0)
    restoreItem:SetScript("OnClick", function()
        if not HGM.managedPlayer or not HGM.managedPlayer.name then chat("Choose a managed player first."); return end
        local recoveryId = tonumber(trim(HGM.recoveryId:GetText()))
        if not recoveryId or recoveryId < 1 or recoveryId ~= math.floor(recoveryId) then chat("Enter a valid recovery ID from the recovery list."); return end
        HGM:RunManagedAction("RESTORE_ITEM", tostring(recoveryId), "Restore recovery record #" .. recoveryId .. " to this character by mail?")
    end)

    self.recoverySelection = makeLabel(panel, "Run List + select newest; use 'Recover id', not the item ID in parentheses.")
    self.recoverySelection:SetPoint("TOPLEFT", 18, -564)
    self.recoverySelection:SetWidth(515)
    self.recoverySelection:SetJustifyH("LEFT")
    self.recoverySelection:SetTextColor(0.7, 0.7, 0.7)
end

function HGM:FilterCommands()
    local term = self.commandSearch and string.lower(trim(self.commandSearch:GetText())) or ""
    self.filteredCommands = {}
    for _, commandName in ipairs((self.bridge and self.bridge.commands) or {}) do
        if term == "" or string.find(string.lower(commandName), term, 1, true) then
            table.insert(self.filteredCommands, commandName)
        end
    end
    self.commandPage = 1
    self:UpdateCommandRows()
end

function HGM:UpdateCommandRows()
    if not self.commandRows then return end
    local pages = math.max(1, math.ceil(#self.filteredCommands / COMMAND_PAGE_SIZE))
    self.commandPage = math.min(math.max(1, self.commandPage or 1), pages)
    local startIndex = (self.commandPage - 1) * COMMAND_PAGE_SIZE + 1
    for index = 1, COMMAND_PAGE_SIZE do
        local row = self.commandRows[index]
        local commandName = self.filteredCommands[startIndex + index - 1]
        if commandName then
            row.commandName = commandName
            row.primary:SetText("." .. commandName)
            row.secondary:SetText("")
            row.selection:Hide()
            row:Show()
        else
            row.commandName = nil
            row:Hide()
        end
    end
    if self.commandPageLabel then self.commandPageLabel:SetText("Page " .. self.commandPage .. " / " .. pages .. "   (" .. #self.filteredCommands .. " matches)") end
    if self.commandPrev then if self.commandPage <= 1 then self.commandPrev:Disable() else self.commandPrev:Enable() end end
    if self.commandNext then if self.commandPage >= pages then self.commandNext:Disable() else self.commandNext:Enable() end end
end

function HGM:BuildCommandsPanel(parent)
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetAllPoints(parent)
    self.commandsPanel = panel

    local title = makeLabel(panel, "RBAC-filtered GM command palette")
    title:SetPoint("TOPLEFT", 18, -18)
    self.commandSearch = makeEditBox(panel, 300)
    self.commandSearch:SetPoint("TOPLEFT", 18, -43)
    self.commandSearch:SetScript("OnTextChanged", function() HGM:FilterCommands() end)
    local refresh = makeButton(panel, "Refresh catalog", 125)
    refresh:SetPoint("LEFT", self.commandSearch, "RIGHT", 8, 0)
    refresh:SetScript("OnClick", function() HGM:RequestCommands() end)

    self.commandRows = {}
    for index = 1, COMMAND_PAGE_SIZE do
        local row = makeCatalogRow(panel, 515, 24, index % 2 == 0)
        row:SetPoint("TOPLEFT", 18, -80 - ((index - 1) * 26))
        row.primary:SetWidth(490)
        row.secondary:SetWidth(1)
        row:SetScript("OnClick", function(button) if button.commandName then HGM.commandEdit:SetText(button.commandName) end end)
        row:Hide()
        self.commandRows[index] = row
    end

    self.commandPrev = makeButton(panel, "<", 34)
    self.commandPrev:SetPoint("TOPLEFT", 18, -398)
    self.commandPrev:SetScript("OnClick", function() HGM.commandPage = math.max(1, HGM.commandPage - 1); HGM:UpdateCommandRows() end)
    self.commandPageLabel = makeLabel(panel, "Page 1 / 1")
    self.commandPageLabel:SetPoint("LEFT", self.commandPrev, "RIGHT", 10, 0)
    self.commandNext = makeButton(panel, ">", 34)
    self.commandNext:SetPoint("LEFT", self.commandPageLabel, "RIGHT", 10, 0)
    self.commandNext:SetScript("OnClick", function()
        local pages = math.max(1, math.ceil(#HGM.filteredCommands / COMMAND_PAGE_SIZE))
        HGM.commandPage = math.min(pages, HGM.commandPage + 1)
        HGM:UpdateCommandRows()
    end)

    local commandLabel = makeLabel(panel, "Command and arguments")
    commandLabel:SetPoint("TOPLEFT", 18, -438)
    self.commandEdit = makeEditBox(panel, 360, 27)
    self.commandEdit:SetPoint("TOPLEFT", 18, -463)
    local insertPlayer = makeButton(panel, "Insert player", 120)
    insertPlayer:SetPoint("LEFT", self.commandEdit, "RIGHT", 8, 0)
    insertPlayer:SetScript("OnClick", function()
        if HGM.managedPlayer and HGM.managedPlayer.name then
            local current = trim(HGM.commandEdit:GetText())
            HGM.commandEdit:SetText(current .. (current ~= "" and " " or "") .. HGM.managedPlayer.name)
        else
            chat("Choose a managed player first.")
        end
    end)

    local helpButton = makeButton(panel, "Show help", 105, 28)
    helpButton:SetPoint("TOPLEFT", 18, -502)
    helpButton:SetScript("OnClick", function()
        local raw = trim(HGM.commandEdit:GetText()):gsub("^%.", "")
        if raw ~= "" then command(".help " .. raw) else chat("Choose or enter a command first.") end
    end)
    local runButton = makeButton(panel, "Run command", 125, 28)
    runButton:SetPoint("LEFT", helpButton, "RIGHT", 10, 0)
    runButton:SetScript("OnClick", function()
        local raw = trim(HGM.commandEdit:GetText()):gsub("^%.", "")
        if raw == "" then chat("Choose or enter a command first."); return end
        HGM:Confirm("Run this GM command?\n\n." .. raw, "." .. raw, "Command requested: ." .. raw)
    end)

    local note = makeLabel(panel, "Search is local and supports any substring. Help and execution still use AzerothCore's normal parser and RBAC checks.")
    note:SetPoint("TOPLEFT", 18, -548)
    note:SetWidth(515)
    note:SetJustifyH("LEFT")
    note:SetTextColor(0.7, 0.7, 0.7)
    self:UpdateCommandRows()
end

function HGM:BuildSpellsPanel(parent)
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetAllPoints(parent)
    self.spellsPanel = panel

    local searchLabel = makeLabel(panel, "Server spell search")
    searchLabel:SetPoint("TOPLEFT", 18, -18)
    self.spellSearch = makeEditBox(panel, 350)
    self.spellSearch:SetPoint("TOPLEFT", 18, -43)
    self.spellSearch:SetScript("OnEnterPressed", function() HGM:LookupSpells() end)
    local searchButton = makeButton(panel, "Search", 78)
    searchButton:SetPoint("LEFT", self.spellSearch, "RIGHT", 8, 0)
    searchButton:SetScript("OnClick", function() HGM:LookupSpells() end)

    self.spellRows = {}
    for index = 1, PAGE_SIZE do
        local row = CreateFrame("Button", nil, panel)
        row:SetWidth(515)
        row:SetHeight(24)
        row:SetPoint("TOPLEFT", 18, -80 - ((index - 1) * 26))

        local background = row:CreateTexture(nil, "BACKGROUND")
        background:SetAllPoints(row)
        background:SetTexture(index % 2 == 0 and 0.10 or 0.04, index % 2 == 0 and 0.10 or 0.04, index % 2 == 0 and 0.10 or 0.04, 0.72)
        local selection = row:CreateTexture(nil, "ARTWORK")
        selection:SetAllPoints(row)
        selection:SetTexture(0.10, 0.62, 0.34, 0.30)
        selection:Hide()
        row.selection = selection
        local highlight = row:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints(row)
        highlight:SetTexture(1.00, 0.82, 0.20, 0.16)

        local icon = row:CreateTexture(nil, "OVERLAY")
        icon:SetWidth(20)
        icon:SetHeight(20)
        icon:SetPoint("LEFT", 3, 0)
        icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        row.icon = icon
        local name = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        name:SetPoint("LEFT", icon, "RIGHT", 7, 0)
        name:SetWidth(300)
        name:SetJustifyH("LEFT")
        row.name = name
        local details = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        details:SetPoint("RIGHT", -8, 0)
        details:SetWidth(175)
        details:SetJustifyH("RIGHT")
        details:SetTextColor(0.64, 0.67, 0.70)
        row.details = details

        row:SetScript("OnClick", function(button) if button.result then HGM:SelectSpell(button.result.id, button.result.name) end end)
        row:SetScript("OnEnter", function(button)
            if button.result then
                GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
                GameTooltip:SetHyperlink("spell:" .. button.result.id)
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row:Hide()
        self.spellRows[index] = row
    end

    self.spellPrev = makeButton(panel, "<", 34)
    self.spellPrev:SetPoint("TOPLEFT", 18, -398)
    self.spellPrev:SetScript("OnClick", function() HGM.spellPage = math.max(1, HGM.spellPage - 1); HGM:UpdateSpellRows() end)
    self.spellPageLabel = makeLabel(panel, "Page 1 / 1")
    self.spellPageLabel:SetPoint("LEFT", self.spellPrev, "RIGHT", 10, 0)
    self.spellNext = makeButton(panel, ">", 34)
    self.spellNext:SetPoint("LEFT", self.spellPageLabel, "RIGHT", 10, 0)
    self.spellNext:SetScript("OnClick", function()
        local pages = math.max(1, math.ceil(#HGM.spellResults / PAGE_SIZE))
        HGM.spellPage = math.min(pages, HGM.spellPage + 1)
        HGM:UpdateSpellRows()
    end)

    local idLabel = makeLabel(panel, "Direct spell ID")
    idLabel:SetPoint("TOPLEFT", 18, -438)
    self.spellId = makeEditBox(panel, 105, 27)
    self.spellId:SetPoint("LEFT", idLabel, "RIGHT", 10, 0)
    local selectId = makeButton(panel, "Select ID", 88)
    selectId:SetPoint("LEFT", self.spellId, "RIGHT", 8, 0)
    selectId:SetScript("OnClick", function()
        local id = tonumber(trim(HGM.spellId:GetText()))
        if id and id > 0 and id == math.floor(id) then HGM:SelectSpell(id) else chat("Enter a valid positive spell ID.") end
    end)

    self.selectedSpellLabel = makeLabel(panel, "Selected: none")
    self.selectedSpellLabel:SetPoint("TOPLEFT", 18, -476)
    self.selectedSpellLabel:SetWidth(515)
    self.selectedSpellLabel:SetJustifyH("LEFT")

    local learn = makeButton(panel, "Learn rank", 105, 28)
    learn:SetPoint("TOPLEFT", 18, -507)
    learn:SetScript("OnClick", function() HGM:LearnSelectedSpell(false) end)
    local learnRanks = makeButton(panel, "Learn all ranks", 130, 28)
    learnRanks:SetPoint("LEFT", learn, "RIGHT", 8, 0)
    learnRanks:SetScript("OnClick", function() HGM:LearnSelectedSpell(true) end)
    local unlearn = makeButton(panel, "Unlearn rank", 125, 28)
    unlearn:SetPoint("LEFT", learnRanks, "RIGHT", 8, 0)
    unlearn:SetScript("OnClick", function() HGM:UnlearnSelectedSpell() end)

    local learnClass = makeButton(panel, "Rebuild normal spellbook for current level", 300, 28)
    learnClass:SetPoint("TOPLEFT", 18, -546)
    learnClass:SetScript("OnClick", function()
        HGM:RunManagedAction("LEARN_CLASS_SPELLS", nil, "Restore baseline, currently available class-trainer, and legitimately earned quest spells for this character?")
    end)

    local note = makeLabel(panel, "Spell learning targets the managed player and is checked by server RBAC. Rebuild does not grant talents or quest completion.")
    note:SetPoint("TOPLEFT", 18, -584)
    note:SetWidth(515)
    note:SetJustifyH("LEFT")
    note:SetTextColor(0.7, 0.7, 0.7)
    self:UpdateSpellRows()
end

function HGM:BuildItemPanel(parent)
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetAllPoints(parent)
    self.itemPanel = panel

    local searchLabel = makeLabel(panel, "Server item search")
    searchLabel:SetPoint("TOPLEFT", 18, -18)

    self.itemSearch = makeEditBox(panel, 300)
    self.itemSearch:SetPoint("TOPLEFT", searchLabel, "BOTTOMLEFT", 0, -6)
    self.itemSearch:SetScript("OnEnterPressed", function() HGM:LookupItems() end)

    local searchButton = makeButton(panel, "Search", 78)
    searchButton:SetPoint("LEFT", self.itemSearch, "RIGHT", 8, 0)
    searchButton:SetScript("OnClick", function() HGM:LookupItems() end)

    local atlasButton = makeButton(panel, "Open AtlasLoot", 118)
    atlasButton:SetPoint("LEFT", searchButton, "RIGHT", 8, 0)
    atlasButton:SetScript("OnClick", function()
        if AtlasLoot_SlashCommand then AtlasLoot_SlashCommand("") end
    end)

    self.itemRows = {}
    for i = 1, PAGE_SIZE do
        local row = CreateFrame("Button", nil, panel)
        row:SetWidth(515)
        row:SetHeight(24)
        row:SetPoint("TOPLEFT", 18, -80 - ((i - 1) * 26))

        local background = row:CreateTexture(nil, "BACKGROUND")
        background:SetAllPoints(row)
        if i % 2 == 0 then
            background:SetTexture(0.10, 0.10, 0.10, 0.72)
        else
            background:SetTexture(0.04, 0.04, 0.04, 0.72)
        end

        local selection = row:CreateTexture(nil, "ARTWORK")
        selection:SetAllPoints(row)
        selection:SetTexture(0.10, 0.62, 0.34, 0.30)
        selection:Hide()
        row.selection = selection

        local highlight = row:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints(row)
        highlight:SetTexture(1.00, 0.82, 0.20, 0.16)

        local icon = row:CreateTexture(nil, "OVERLAY")
        icon:SetWidth(20)
        icon:SetHeight(20)
        icon:SetPoint("LEFT", 3, 0)
        icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        row.icon = icon

        local name = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        name:SetPoint("LEFT", icon, "RIGHT", 7, 0)
        name:SetWidth(255)
        name:SetHeight(20)
        name:SetJustifyH("LEFT")
        row.name = name

        local details = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        details:SetPoint("RIGHT", -8, 0)
        details:SetWidth(210)
        details:SetHeight(20)
        details:SetJustifyH("RIGHT")
        details:SetTextColor(0.64, 0.67, 0.70)
        row.details = details

        row:SetScript("OnClick", function(button)
            if button.result then
                HGM:SelectItem(button.result.id, button.result.name, button.result.link)
            end
        end)
        row:SetScript("OnEnter", function(button)
            if button.result then
                GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
                GameTooltip:SetHyperlink("item:" .. button.result.id .. ":0:0:0:0:0:0:0")
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row:Hide()
        self.itemRows[i] = row
    end

    self.itemPrev = makeButton(panel, "<", 34)
    self.itemPrev:SetPoint("TOPLEFT", 18, -398)
    self.itemPrev:SetScript("OnClick", function()
        HGM.itemPage = math.max(1, HGM.itemPage - 1)
        HGM:UpdateItemRows()
    end)

    self.itemPageLabel = makeLabel(panel, "Page 1 / 1")
    self.itemPageLabel:SetPoint("LEFT", self.itemPrev, "RIGHT", 10, 0)

    self.itemNext = makeButton(panel, ">", 34)
    self.itemNext:SetPoint("LEFT", self.itemPageLabel, "RIGHT", 10, 0)
    self.itemNext:SetScript("OnClick", function()
        local pages = math.max(1, math.ceil(#HGM.itemResults / PAGE_SIZE))
        HGM.itemPage = math.min(pages, HGM.itemPage + 1)
        HGM:UpdateItemRows()
    end)

    self.itemSortButton = makeButton(panel, "Sort: Item level", 120)
    self.itemSortButton:SetPoint("LEFT", self.itemNext, "RIGHT", 14, 0)
    self.itemSortButton:SetScript("OnClick", function() HGM:CycleItemSort() end)

    local idLabel = makeLabel(panel, "Direct item ID")
    idLabel:SetPoint("TOPLEFT", 18, -438)
    self.itemId = makeEditBox(panel, 105, 27)
    self.itemId:SetPoint("LEFT", idLabel, "RIGHT", 10, 0)
    local idButton = makeButton(panel, "Select ID", 82)
    idButton:SetPoint("LEFT", self.itemId, "RIGHT", 8, 0)
    idButton:SetScript("OnClick", function()
        local id = tonumber(trim(HGM.itemId:GetText()))
        if id and id > 0 then HGM:SelectItem(id, nil, nil) else chat("Enter a valid positive item ID.") end
    end)

    self.selectedItemLabel = makeLabel(panel, "Selected: none")
    self.selectedItemLabel:SetPoint("TOPLEFT", 18, -476)
    self.selectedItemLabel:SetWidth(515)
    self.selectedItemLabel:SetJustifyH("LEFT")

    self.recipientLabel = makeLabel(panel, "Item recipient: self")
    self.recipientLabel:SetPoint("TOPLEFT", 18, -505)

    local quantityLabel = makeLabel(panel, "Quantity")
    quantityLabel:SetPoint("TOPLEFT", 18, -538)
    self.quantity = makeEditBox(panel, 70, 27)
    self.quantity:SetPoint("LEFT", quantityLabel, "RIGHT", 10, 0)
    self.quantity:SetText("1")

    local giveButton = makeButton(panel, "Give to target / self", 170, 28)
    giveButton:SetPoint("LEFT", self.quantity, "RIGHT", 12, 0)
    giveButton:SetScript("OnClick", function() HGM:GiveSelectedItem() end)

    local hint = makeLabel(panel, "Rows use AtlasLoot-style icons and tooltips. Middle-click AtlasLoot to select here. Server RBAC authorizes actions.")
    hint:SetPoint("TOPLEFT", 18, -579)
    hint:SetWidth(515)
    hint:SetJustifyH("LEFT")
    hint:SetTextColor(0.7, 0.7, 0.7)
    self:UpdateItemRows()
    panel:EnableMouseWheel(true)
    panel:SetScript("OnMouseWheel", function(_, delta)
        local pages = math.max(1, math.ceil(#HGM.itemResults / PAGE_SIZE))
        if delta < 0 then
            HGM.itemPage = math.min(pages, HGM.itemPage + 1)
        else
            HGM.itemPage = math.max(1, HGM.itemPage - 1)
        end
        HGM:UpdateItemRows()
    end)
end

function HGM:BuildTravelPanel(parent)
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetAllPoints(parent)
    self.travelPanel = panel

    local searchLabel = makeLabel(panel, "Server destination search")
    searchLabel:SetPoint("TOPLEFT", 18, -18)

    self.teleSearch = makeEditBox(panel, 330)
    self.teleSearch:SetPoint("TOPLEFT", searchLabel, "BOTTOMLEFT", 0, -6)
    self.teleSearch:SetScript("OnEnterPressed", function() HGM:LookupTeleports() end)

    local searchButton = makeButton(panel, "Search", 78)
    searchButton:SetPoint("LEFT", self.teleSearch, "RIGHT", 8, 0)
    searchButton:SetScript("OnClick", function() HGM:LookupTeleports() end)

    self.teleRows = {}
    for i = 1, PAGE_SIZE do
        local row = makeButton(panel, "", 515, 24)
        row:SetPoint("TOPLEFT", 18, -80 - ((i - 1) * 26))
        row:GetFontString():SetJustifyH("LEFT")
        row:SetScript("OnClick", function(button)
            if button.result then HGM:SelectTele(button.result.id, button.result.name) end
        end)
        row:Hide()
        self.teleRows[i] = row
    end

    self.telePrev = makeButton(panel, "<", 34)
    self.telePrev:SetPoint("TOPLEFT", 18, -398)
    self.telePrev:SetScript("OnClick", function()
        HGM.telePage = math.max(1, HGM.telePage - 1)
        HGM:UpdateTeleRows()
    end)

    self.telePageLabel = makeLabel(panel, "Page 1 / 1")
    self.telePageLabel:SetPoint("LEFT", self.telePrev, "RIGHT", 10, 0)

    self.teleNext = makeButton(panel, ">", 34)
    self.teleNext:SetPoint("LEFT", self.telePageLabel, "RIGHT", 10, 0)
    self.teleNext:SetScript("OnClick", function()
        local pages = math.max(1, math.ceil(#HGM.teleResults / PAGE_SIZE))
        HGM.telePage = math.min(pages, HGM.telePage + 1)
        HGM:UpdateTeleRows()
    end)

    self.selectedTeleLabel = makeLabel(panel, "Selected: none")
    self.selectedTeleLabel:SetPoint("TOPLEFT", 18, -444)
    self.selectedTeleLabel:SetWidth(515)
    self.selectedTeleLabel:SetJustifyH("LEFT")

    local selfButton = makeButton(panel, "Teleport self", 130, 30)
    selfButton:SetPoint("TOPLEFT", 18, -484)
    selfButton:SetScript("OnClick", function() HGM:Teleport("self") end)

    local targetButton = makeButton(panel, "Teleport target", 140, 30)
    targetButton:SetPoint("LEFT", selfButton, "RIGHT", 10, 0)
    targetButton:SetScript("OnClick", function() HGM:Teleport("target") end)

    local groupButton = makeButton(panel, "Teleport target's group", 190, 30)
    groupButton:SetPoint("LEFT", targetButton, "RIGHT", 10, 0)
    groupButton:SetScript("OnClick", function() HGM:Teleport("group") end)

    local note = makeLabel(panel, "This MVP uses maintained game_tele destinations. Curated in-instance boss checkpoints come with the server module.")
    note:SetPoint("TOPLEFT", 18, -535)
    note:SetWidth(515)
    note:SetJustifyH("LEFT")
    note:SetTextColor(0.7, 0.7, 0.7)
    self:UpdateTeleRows()
    panel:EnableMouseWheel(true)
    panel:SetScript("OnMouseWheel", function(_, delta)
        local pages = math.max(1, math.ceil(#HGM.teleResults / PAGE_SIZE))
        if delta < 0 then
            HGM.telePage = math.min(pages, HGM.telePage + 1)
        else
            HGM.telePage = math.max(1, HGM.telePage - 1)
        end
        HGM:UpdateTeleRows()
    end)
end

function HGM:BuildUI()
    if self.uiReady then return end
    if self.frame then
        chat("The panel is only partially initialized. Run /reload to rebuild it cleanly.")
        return
    end

    HomebrewGMDB = HomebrewGMDB or {}
    local frame = CreateFrame("Frame", "HomebrewGMFrame", UIParent)
    frame:SetWidth(570)
    frame:SetHeight(720)
    frame:SetPoint(HomebrewGMDB.point or "CENTER", UIParent, HomebrewGMDB.relativePoint or "CENTER", HomebrewGMDB.x or 0, HomebrewGMDB.y or 0)
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true,
        tileSize = 32,
        edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
    frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relativePoint, x, y = self:GetPoint(1)
        HomebrewGMDB.point, HomebrewGMDB.relativePoint, HomebrewGMDB.x, HomebrewGMDB.y = point, relativePoint, x, y
    end)
    frame:Hide()
    self.frame = frame
    table.insert(UISpecialFrames, "HomebrewGMFrame")

    local title = makeLabel(frame, "Homebrew GM", 16)
    title:SetPoint("TOPLEFT", 18, -18)

    local publisher = makeLabel(frame, "by PMZFX", 10)
    publisher:SetPoint("TOPLEFT", 18, -34)
    publisher:SetTextColor(0.65, 0.65, 0.65)

    self.managedHeader = makeLabel(frame, "Managed player: |cffaaaaaanone|r")
    self.managedHeader:SetPoint("TOPLEFT", 145, -20)
    self.managedHeader:SetWidth(370)
    self.managedHeader:SetJustifyH("LEFT")

    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -5, -5)

    self.playersTab = makeButton(frame, "Players", 78, 28)
    self.playersTab:SetPoint("TOPLEFT", 18, -48)
    self.playersTab:SetScript("OnClick", function() HGM:ShowTab("players") end)

    self.characterTab = makeButton(frame, "Character", 90, 28)
    self.characterTab:SetPoint("LEFT", self.playersTab, "RIGHT", 6, 0)
    self.characterTab:SetScript("OnClick", function() HGM:ShowTab("character") end)

    self.spellsTab = makeButton(frame, "Spells", 70, 28)
    self.spellsTab:SetPoint("LEFT", self.characterTab, "RIGHT", 6, 0)
    self.spellsTab:SetScript("OnClick", function() HGM:ShowTab("spells") end)

    self.itemTab = makeButton(frame, "Items", 60, 28)
    self.itemTab:SetPoint("LEFT", self.spellsTab, "RIGHT", 6, 0)
    self.itemTab:SetScript("OnClick", function() HGM:ShowTab("items") end)

    self.travelTab = makeButton(frame, "Travel", 65, 28)
    self.travelTab:SetPoint("LEFT", self.itemTab, "RIGHT", 6, 0)
    self.travelTab:SetScript("OnClick", function() HGM:ShowTab("travel") end)

    self.commandsTab = makeButton(frame, "Commands", 95, 28)
    self.commandsTab:SetPoint("LEFT", self.travelTab, "RIGHT", 6, 0)
    self.commandsTab:SetScript("OnClick", function() HGM:ShowTab("commands") end)

    local body = CreateFrame("Frame", nil, frame)
    body:SetPoint("TOPLEFT", 8, -80)
    body:SetPoint("BOTTOMRIGHT", -8, 38)
    self:BuildPlayersPanel(body)
    self:BuildCharacterPanel(body)
    self:BuildSpellsPanel(body)
    self:BuildItemPanel(body)
    self:BuildTravelPanel(body)
    self:BuildCommandsPanel(body)

    self.status = makeLabel(frame, "Ready. Commands are checked by AzerothCore RBAC.")
    self.status:SetPoint("BOTTOMLEFT", 18, 18)
    self.status:SetWidth(530)
    self.status:SetJustifyH("LEFT")
    self.status:SetTextColor(0.4, 0.9, 0.6)

    self.uiReady = true
    self:UpdateManagedPlayer()
    self:ShowTab("players")
end

function HGM:BuildMinimapButton()
    if self.minimapButton then return end
    local button = CreateFrame("Button", "HomebrewGMMinimapButton", Minimap)
    button:SetWidth(32)
    button:SetHeight(32)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(Minimap:GetFrameLevel() + 8)
    button:SetClampedToScreen(true)
    button:SetMovable(true)
    button:EnableMouse(true)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:RegisterForDrag("LeftButton")

    if HomebrewGMDB.minimapX and HomebrewGMDB.minimapY then
        button:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", HomebrewGMDB.minimapX, HomebrewGMDB.minimapY)
    else
        button:SetPoint("BOTTOMLEFT", Minimap, "BOTTOMLEFT", -6, -6)
    end

    local icon = button:CreateTexture(nil, "BACKGROUND")
    icon:SetTexture("Interface\\Icons\\INV_Misc_Gear_01")
    icon:SetWidth(20)
    icon:SetHeight(20)
    icon:SetPoint("CENTER", 0, 0)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetWidth(54)
    border:SetHeight(54)
    border:SetPoint("TOPLEFT", 0, 0)

    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")
    button:SetScript("OnClick", function(_, mouseButton)
        if mouseButton == "RightButton" then
            button:ClearAllPoints()
            button:SetPoint("BOTTOMLEFT", Minimap, "BOTTOMLEFT", -6, -6)
            HomebrewGMDB.minimapX, HomebrewGMDB.minimapY = nil, nil
        else
            HGM:Toggle()
        end
    end)
    button:SetScript("OnDragStart", function(self)
        local left, bottom = self:GetLeft(), self:GetBottom()
        self:ClearAllPoints()
        self:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left, bottom)
        self:StartMoving()
    end)
    button:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        HomebrewGMDB.minimapX, HomebrewGMDB.minimapY = self:GetLeft(), self:GetBottom()
    end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Homebrew GM")
        GameTooltip:AddLine("by PMZFX", 0.65, 0.65, 0.65)
        GameTooltip:AddLine("Left-click: open panel", 1, 1, 1)
        GameTooltip:AddLine("Drag: move button", 1, 1, 1)
        GameTooltip:AddLine("Right-click: reset position", 1, 1, 1)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    self.minimapButton = button
end

function HGM:HookAtlasLoot()
    if self.atlasHooked then return end
    for i = 1, 30 do
        local button = getglobal("AtlasLootItem_" .. i)
        if button then
            button:HookScript("OnEnter", function(atlasButton)
                local id = tonumber(atlasButton.itemID)
                if id then
                    if AtlasLootTooltip and AtlasLootTooltip:IsShown() then
                        AtlasLootTooltip:AddLine("|cff33ff99Homebrew GM: middle-click to select|r")
                        AtlasLootTooltip:Show()
                    end
                end
            end)
            button:HookScript("OnMouseUp", function(atlasButton, mouseButton)
                if mouseButton == "MiddleButton" then
                    local id = tonumber(atlasButton.itemID)
                    if id then
                        local name, link = GetItemInfo(id)
                        HGM:SelectItem(id, name, link, true)
                    end
                end
            end)
        end
    end
    self.atlasHooked = true
end

local events = CreateFrame("Frame")
SLASH_HOMEBREWGM1 = "/hgm"
SLASH_HOMEBREWGM2 = "/homebrewgm"
SlashCmdList["HOMEBREWGM"] = function() HGM:Toggle() end

events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("CHAT_MSG_SYSTEM")
events:RegisterEvent("CHAT_MSG_ADDON")
events:RegisterEvent("PLAYER_TARGET_CHANGED")
events:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_LOGIN" then
        HGM:BuildUI()
        HGM:BuildMinimapButton()
        HGM:HookAtlasLoot()
        HGM:BridgeStart()
        chat("1.0.1 by PMZFX loaded. Use /hgm, the minimap gear, or middle-click an AtlasLoot item.")
    elseif event == "CHAT_MSG_SYSTEM" then
        HGM:ParseSystemMessage(...)
    elseif event == "CHAT_MSG_ADDON" then
        local prefix, message = ...
        HGM:BridgeOnAddonMessage(prefix, message)
    elseif event == "PLAYER_TARGET_CHANGED" then
        HGM:UpdateTarget()
    end
end)

events:SetScript("OnUpdate", function()
    HGM:BridgeTick()
    if HGM.lookupMode and GetTime() > HGM.lookupDeadline then
        local count = 0
        if HGM.lookupMode == "items" then
            count = #HGM.itemResults
        elseif HGM.lookupMode == "teleports" then
            count = #HGM.teleResults
        elseif HGM.lookupMode == "spells" then
            count = #HGM.spellResults
        end
        HGM:SetStatus("Lookup complete: " .. count .. " results captured.")
        HGM.lookupMode = nil
    end
end)
