local addonName, ns = ...
local L = BotinventorySync_L

local defaults = {
    widgetPoint = { "TOP", "UIParent", "TOP", 0, -60 },
    bagPoint = { "CENTER", "UIParent", "CENTER", 150, 0 },
    locked = false,
    excludeKeyring = true,
    showEquippedBags = true,
    bagCols = 10,
    autoRefresh = true,
    scanTimeout = 10,
    widgetVertical = false,
    widgetScale = 1.0,
    itemCache = {},
    localeMaps = {},
    localeBuilt = {},
    equippedBags = {},
}

local state = {
    activeBot = nil,
    activeShortName = nil,
    scanningBot = nil,
    mutedBots = {},
    expectedStacks = 0,
    totalBagSlots = 0,
    rawItems = {},
    equippedBagItems = {},
    parsedItems = {},
    gold = 0,
    silver = 0,
    copper = 0,
    freeSlots = 0,
    scanTimer = nil,
    timedOut = false,
}

local COLOR_TO_QUALITY = {
    ["9d9d9d"] = 0,
    ["ffffff"] = 1,
    ["1eff00"] = 2,
    ["0070dd"] = 3,
    ["a335ee"] = 4,
    ["ff8000"] = 5,
    ["e6cc80"] = 6,
}

local function StripColors(text)
    if not text then return "" end
    return text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
end

local function CleanName(name)
    if not name then return "" end
    local clean = StripColors(name):match("^%s*(.-)%s*$")
    local noRealm = clean:match("^([^-]+)") or clean
    local firstWord = noRealm:match("^([^%s]+)")
    return (firstWord and firstWord ~= "") and firstWord or noRealm
end

local function SafeGetItemInfo(item)
    if C_Item and C_Item.GetItemInfo then
        return C_Item.GetItemInfo(item)
    elseif GetItemInfo then
        return GetItemInfo(item)
    end
    return nil
end

local function SafeGetItemIcon(itemID)
    if not itemID then return nil end
    if C_Item and C_Item.GetItemIconByID then
        return C_Item.GetItemIconByID(itemID)
    elseif GetItemIcon then
        return GetItemIcon(itemID)
    end
    return nil
end

local function GetLocaleMap()
    local loc = GetLocale()
    BotinventorySyncDB.localeMaps[loc] = BotinventorySyncDB.localeMaps[loc] or {}
    return BotinventorySyncDB.localeMaps[loc]
end

local buildIndex = 1
local buildTicker = nil

local function BuildClientLocaleMap()
    if not BotinventorySync_ItemIDs then return end
    local total = #BotinventorySync_ItemIDs
    local map = GetLocaleMap()

    if buildIndex > total then
        if buildTicker then
            buildTicker:Cancel()
            buildTicker = nil
        end
        BotinventorySyncDB.localeBuilt[GetLocale()] = true
        return
    end

    local limit = math.min(buildIndex + 1499, total)
    for i = buildIndex, limit do
        local id = BotinventorySync_ItemIDs[i]
        local name = SafeGetItemInfo(id)
        if name then
            map[name] = id
        end
    end
    buildIndex = limit + 1
end

local function StartLocaleMapBuilder()
    if not BotinventorySyncDB or not BotinventorySync_ItemIDs then return end
    local loc = GetLocale()
    if BotinventorySyncDB.localeBuilt[loc] then return end
    if buildTicker then buildTicker:Cancel() end
    buildIndex = 1
    buildTicker = C_Timer.NewTicker(0.05, BuildClientLocaleMap)
end

local function ResolveItemID(itemName)
    if not itemName then return nil end
    if BotinventorySyncDB then
        local map = GetLocaleMap()
        if map[itemName] then return map[itemName] end
        if BotinventorySyncDB.itemCache[itemName] then return BotinventorySyncDB.itemCache[itemName] end
    end
    local _, link = SafeGetItemInfo(itemName)
    if link then
        local id = tonumber(link:match("Hitem:(%d+)"))
        if id and BotinventorySyncDB then
            GetLocaleMap()[itemName] = id
            BotinventorySyncDB.itemCache[itemName] = id
            return id
        end
    end
    return nil
end

local function SaveCurrentPlayerBags()
    if not BotinventorySyncDB then return end
    local playerName = CleanName(UnitName("player"))
    if not playerName or playerName == "" then return end

    local bags = {}
    for bagIndex = 1, 4 do
        local invSlot
        if C_Container and C_Container.ContainerIDToInventoryID then
            invSlot = C_Container.ContainerIDToInventoryID(bagIndex)
        elseif ContainerIDToInventoryID then
            invSlot = ContainerIDToInventoryID(bagIndex)
        else
            invSlot = 19 + bagIndex
        end

        local itemID = GetInventoryItemID("player", invSlot)
        if itemID then
            local name = SafeGetItemInfo(itemID)
            if not name then
                local link = GetInventoryItemLink("player", invSlot)
                if link then
                    name = link:match("%[([^%]]+)%]")
                end
            end
            if name then
                GetLocaleMap()[name] = itemID
                BotinventorySyncDB.itemCache[name] = itemID
            end
            table.insert(bags, {
                id = itemID,
                name = name,
            })
        end
    end

    BotinventorySyncDB.equippedBags[playerName] = bags
end


---------------------------------------БЛОК-2---------------------------------------


local function GetKeyringOffset()
    if BotinventorySyncDB and BotinventorySyncDB.excludeKeyring then
        return 3
    end
    return 0
end

local function RebuildVisibleItems()
    state.parsedItems = {}
    state.equippedBagItems = {}

    local savedBags = nil
    if BotinventorySyncDB and BotinventorySyncDB.equippedBags and state.activeShortName then
        savedBags = BotinventorySyncDB.equippedBags[state.activeShortName]
    end

    if savedBags and #savedBags > 0 then
        local toSubtractByName = {}
        for _, b in ipairs(savedBags) do
            local bName = b.name or (b.id and SafeGetItemInfo(b.id))
            if bName then
                toSubtractByName[bName] = (toSubtractByName[bName] or 0) + 1
            end
            table.insert(state.equippedBagItems, {
                name = bName or "Сумка",
                colorHex = "1eff00",
                count = 1,
                itemID = b.id,
                isEquippedBag = true,
            })
        end

        for _, item in ipairs(state.rawItems) do
            local sub = toSubtractByName[item.name] or 0
            if sub > 0 then
                local taken = math.min(item.count, sub)
                toSubtractByName[item.name] = sub - taken
                local left = item.count - taken
                if left > 0 then
                    table.insert(state.parsedItems, {
                        name = item.name,
                        colorHex = item.colorHex,
                        count = left,
                        itemID = item.itemID,
                    })
                end
            else
                table.insert(state.parsedItems, item)
            end
        end
    else
        local skipped = 0
        for _, item in ipairs(state.rawItems) do
            local isContainer = false
            if item.itemID then
                local _, _, _, _, _, _, _, _, _, _, _, classID = SafeGetItemInfo(item.itemID)
                if classID == 1 or classID == 11 then
                    isContainer = true
                end
            end

            if isContainer and skipped < 4 then
                local canSkip = math.min(item.count, 4 - skipped)
                for _ = 1, canSkip do
                    table.insert(state.equippedBagItems, {
                        name = item.name,
                        colorHex = item.colorHex,
                        count = 1,
                        itemID = item.itemID,
                        isEquippedBag = true,
                    })
                end
                skipped = skipped + canSkip
                local left = item.count - canSkip
                if left > 0 then
                    table.insert(state.parsedItems, {
                        name = item.name,
                        colorHex = item.colorHex,
                        count = left,
                        itemID = item.itemID,
                    })
                end
            else
                table.insert(state.parsedItems, item)
            end
        end
    end

    if state.expectedStacks > 0 then
        local realOccupied = math.max(0, state.expectedStacks - #state.equippedBagItems)
        local realFree = math.max(0, state.freeSlots - GetKeyringOffset())
        state.totalBagSlots = realOccupied + realFree
    end
end

local function LearnItemFromLink(link)
    if not link or not BotinventorySyncDB then return end
    local id = tonumber(link:match("Hitem:(%d+)"))
    local name = link:match("%[([^%]]+)%]")
    if id and name then
        GetLocaleMap()[name] = id
        if not BotinventorySyncDB.itemCache[name] then
            BotinventorySyncDB.itemCache[name] = id
            if ns.BagFrame and ns.BagFrame:IsShown() then
                for _, item in ipairs(state.rawItems) do
                    if item.name == name then
                        item.itemID = id
                    end
                end
                RebuildVisibleItems()
                ns.UpdateBagUI()
            end
        end
    end
end

local function FinishScan(isTimeout)
    if state.scanTimer then
        state.scanTimer:Cancel()
        state.scanTimer = nil
    end
    state.scanningBot = nil
    if isTimeout and (state.expectedStacks == 0 or #state.rawItems < state.expectedStacks) then
        state.timedOut = true
    else
        state.timedOut = false
    end
    RebuildVisibleItems()
    ns.UpdateBagUI()
end

local function ParseItemsMessage(msg)
    -- Универсальный шаблон для любого языка клиента: "<Текст>: <стаков> (<текст>: <свободно>, <золото>)"
    local totalStr, freeStr, moneyPart = msg:match(":%s*(%d+)%s*%([^:%)]+:%s*(%d+),%s*([^%)]+)%)")
    if totalStr and moneyPart and moneyPart:find("%d+[gsc]") then
        state.expectedStacks = tonumber(totalStr) or 0
        state.freeSlots = tonumber(freeStr) or 0
        state.totalBagSlots = state.expectedStacks + state.freeSlots
        state.rawItems = {}
        state.parsedItems = {}

        state.gold = tonumber(moneyPart:match("(%d+)g")) or 0
        state.silver = tonumber(moneyPart:match("(%d+)s")) or 0
        state.copper = tonumber(moneyPart:match("(%d+)c")) or 0
    end

    local pos = 1
    while true do
        local s, e, _, itemName = msg:find("(%[)([^%]]+)%]", pos)
        if not s then break end

        local prefix = msg:sub(math.max(1, s - 10), s - 1)
        local colorHex = prefix:match("|cff(%x%x%x%x%x%x)$") or "ffffff"

        local nextComma = msg:find(",", e + 1) or (#msg + 1)
        local tail = msg:sub(e + 1, nextComma - 1)
        local count = tonumber(tail:match("x(%d+)")) or 1

        local itemID = ResolveItemID(itemName)
        if itemID and C_Item and C_Item.RequestLoadItemDataByID then
            C_Item.RequestLoadItemDataByID(itemID)
        end

        table.insert(state.rawItems, {
            name = itemName,
            colorHex = colorHex:lower(),
            count = count,
            itemID = itemID,
        })

        pos = nextComma + 1
    end

    RebuildVisibleItems()
    ns.UpdateBagUI()

    if state.expectedStacks > 0 and #state.rawItems >= state.expectedStacks then
        FinishScan()
    end
end

local function WhisperFilter(self, event, msg, author, ...)
    local shortAuthor = CleanName(author)
    local now = GetTime()

    for botName, exp in pairs(state.mutedBots) do
        if exp < now then
            state.mutedBots[botName] = nil
        end
    end

    local isMuted = state.mutedBots[shortAuthor] and state.mutedBots[shortAuthor] >= now
    local isCurrentTarget = (state.scanningBot == shortAuthor)

    if not isMuted and not isCurrentTarget then
        return false
    end

    local plain = StripColors(msg)
    local isHeader = plain:match(":%s*%d+%s*%([^:%)]+:%s*%d+,%s*%d+[gsc]") ~= nil
    if isHeader or plain:find("%[[^%]]+%]") then
        state.mutedBots[shortAuthor] = now + 3.0
        if shortAuthor == state.activeShortName and isCurrentTarget then
            ParseItemsMessage(msg)
        end
        return true
    end
    return false
end

local function OutgoingWhisperFilter(self, event, msg, target, ...)
    local shortTarget = CleanName(target)
    if msg == "items" and (state.scanningBot == shortTarget or (state.mutedBots[shortTarget] and state.mutedBots[shortTarget] >= GetTime())) then
        return true
    end
    return false
end

ChatFrame_AddMessageEventFilter("CHAT_MSG_WHISPER", WhisperFilter)
ChatFrame_AddMessageEventFilter("CHAT_MSG_WHISPER_INFORM", OutgoingWhisperFilter)


---------------------------------------БЛОК-3---------------------------------------


local function SetBagTitle(text)
    if ns.BagFrame.TitleContainer and ns.BagFrame.TitleContainer.TitleText then
        ns.BagFrame.TitleContainer.TitleText:SetText(text)
    elseif ns.BagFrame.TitleText then
        ns.BagFrame.TitleText:SetText(text)
    end
end

function ns.RequestBotInventory(botUnit)
    if not UnitExists(botUnit) then return end
    local name, realm = UnitName(botUnit)
    if not name then return end

    local fullName = realm and realm ~= "" and (name .. "-" .. realm) or name
    local shortName = CleanName(fullName)
    local timeout = (BotinventorySyncDB and BotinventorySyncDB.scanTimeout) or 10

    state.activeBot = fullName
    state.activeShortName = shortName
    state.scanningBot = shortName
    state.mutedBots[shortName] = GetTime() + timeout
    state.rawItems = {}
    state.equippedBagItems = {}
    state.parsedItems = {}
    state.expectedStacks = 0
    state.timedOut = false

    SetBagTitle(string.format(L.BAG_LOADING, shortName))
    if ns.slotButtons then
        for i = 1, #ns.slotButtons do
            ns.slotButtons[i]:Hide()
        end
    end
    if ns.LoadingOverlayText then
        ns.LoadingOverlayText:SetText(string.format(L.BAG_LOADING, shortName))
        ns.LoadingOverlayText:Show()
    end
    ns.BagFrame:Show()

    ns.UpdateWidgetSelection()

    if state.scanTimer then state.scanTimer:Cancel() end
    state.scanTimer = C_Timer.NewTimer(timeout, function()
        if state.scanningBot == shortName then
            FinishScan(true)
        end
    end)

    SendChatMessage("items", "WHISPER", nil, fullName)
end

local function RefreshActiveBotDelayed(delay)
    C_Timer.After(delay or 0.5, function()
        if state.activeBot and ns.BagFrame and ns.BagFrame:IsShown() then
            for i = 1, 4 do
                local unit = "party" .. i
                if UnitExists(unit) then
                    local n, r = UnitName(unit)
                    local full = r and r ~= "" and (n .. "-" .. r) or n
                    if full == state.activeBot then
                        ns.RequestBotInventory(unit)
                        return
                    end
                end
            end
        end
    end)
end

local function RequestItemFromBot(itemData)
    if not state.activeBot or not itemData then return end
    local query = "[" .. itemData.name .. "]"
    if TradeFrame and TradeFrame:IsShown() then
        SendChatMessage("give " .. query, "WHISPER", nil, state.activeBot)
    else
        SendChatMessage("t " .. query, "WHISPER", nil, state.activeBot)
    end
end

local function SendBotItemAction(cmd, itemData)
    if not state.activeBot or not itemData then return end
    local query = "[" .. itemData.name .. "]"
    SendChatMessage(cmd .. " " .. query, "WHISPER", nil, state.activeBot)

    -- Если сняли или надели сумку, сразу корректируем кэш надетых сумок этого бота
    if BotinventorySyncDB and BotinventorySyncDB.equippedBags and state.activeShortName then
        local list = BotinventorySyncDB.equippedBags[state.activeShortName]
        if list then
            if cmd == "unequip" then
                for idx, b in ipairs(list) do
                    local bName = b.name or (b.id and SafeGetItemInfo(b.id))
                    if bName == itemData.name then
                        table.remove(list, idx)
                        break
                    end
                end
            elseif cmd == "equip" and itemData.itemID then
                local _, _, _, _, _, _, _, _, _, _, _, classID = SafeGetItemInfo(itemData.itemID)
                if (classID == 1 or classID == 11) and #list < 4 then
                    table.insert(list, { id = itemData.itemID, name = itemData.name })
                end
            end
        end
    end
        if not BotinventorySyncDB or BotinventorySyncDB.autoRefresh ~= false then
        RefreshActiveBotDelayed(0.6)
    end
end

local function RequestMoneyFromBot(g, s, c)
    if not state.activeBot then return end
    local parts = {}
    if g and g > 0 then table.insert(parts, g .. "g") end
    if s and s > 0 then table.insert(parts, s .. "s") end
    if c and c > 0 then table.insert(parts, c .. "c") end

    if #parts == 0 then return end
    local amountStr = table.concat(parts, " ")

    if TradeFrame and TradeFrame:IsShown() then
        SendChatMessage("give " .. amountStr, "WHISPER", nil, state.activeBot)
    else
        SendChatMessage("t " .. amountStr, "WHISPER", nil, state.activeBot)
    end
end

-- ============================================================================
-- КОНТЕКСТНОЕ МЕНЮ ПО ПКМ В СТИЛЕ WOW
-- ============================================================================

local ContextMenu = CreateFrame("Frame", "BotinventorySyncContextMenu", UIParent, "BackdropTemplate")
ContextMenu:SetFrameStrata("FULLSCREEN_DIALOG")
ContextMenu:SetClampedToScreen(true)
ContextMenu:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 }
})
ContextMenu:SetBackdropColor(0.06, 0.06, 0.08, 0.95)
ContextMenu:SetBackdropBorderColor(0.7, 0.6, 0.25, 1)
ContextMenu:Hide()

local menuButtons = {}
local MENU_ITEM_HEIGHT = 20
local MENU_WIDTH = 135

for i = 1, 6 do
    local mb = CreateFrame("Button", nil, ContextMenu)
    mb:SetSize(MENU_WIDTH - 10, MENU_ITEM_HEIGHT)
    mb:SetPoint("TOPLEFT", ContextMenu, "TOPLEFT", 5, -5 - (i - 1) * MENU_ITEM_HEIGHT)

    mb.hl = mb:CreateTexture(nil, "HIGHLIGHT")
    mb.hl:SetAllPoints()
    mb.hl:SetColorTexture(1, 0.82, 0, 0.25)

    mb.text = mb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    mb.text:SetPoint("LEFT", 6, 0)
    mb.text:SetJustifyH("LEFT")

    menuButtons[i] = mb
end

-- Закрываем контекстное меню при клике ЛКМ или ПКМ в любое место вне самого меню
local menuCloseWatcher = CreateFrame("Frame")
menuCloseWatcher:RegisterEvent("GLOBAL_MOUSE_DOWN")
menuCloseWatcher:SetScript("OnEvent", function()
    if ContextMenu:IsShown() and not ContextMenu:IsMouseOver() then
        ContextMenu:Hide()
    end
end)

local function ShowItemContextMenu(anchorBtn, itemData, isEquippedBag)
    if not itemData then return end
    local options
    if isEquippedBag then
        options = {
            { label = L.MENU_UNEQUIP, func = function() SendBotItemAction("unequip", itemData) end },
        }
    else
        options = {
            { label = L.MENU_TRADE, func = function() RequestItemFromBot(itemData) end },
            { label = L.MENU_EQUIP, func = function() SendBotItemAction("equip", itemData) end },
            { label = L.MENU_USE, func = function() SendBotItemAction("use", itemData) end },
            { label = L.MENU_SELL, func = function() SendBotItemAction("sell", itemData) end },
            { label = L.MENU_DESTROY, func = function() SendBotItemAction("destroy", itemData) end },
        }
    end

    for i = 1, #menuButtons do
        local mb = menuButtons[i]
        local opt = options[i]
        if opt then
            mb.text:SetText(opt.label)
            mb:SetScript("OnClick", function()
                ContextMenu:Hide()
                opt.func()
            end)
            mb:Show()
        else
            mb:Hide()
        end
    end

    ContextMenu:SetSize(MENU_WIDTH, #options * MENU_ITEM_HEIGHT + 10)
    ContextMenu:ClearAllPoints()
    ContextMenu:SetPoint("TOPLEFT", anchorBtn, "BOTTOMRIGHT", -4, 4)
    ContextMenu:Show()
end


---------------------------------------БЛОК-4---------------------------------------


local MoneyDialog = CreateFrame("Frame", "BotinventorySyncMoneyDialog", UIParent, "BackdropTemplate")
MoneyDialog:SetSize(250, 115)
MoneyDialog:SetPoint("CENTER")
MoneyDialog:SetFrameStrata("DIALOG")
MoneyDialog:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 }
})
MoneyDialog.solidBg = MoneyDialog:CreateTexture(nil, "BACKGROUND", nil, -1)
MoneyDialog.solidBg:SetPoint("TOPLEFT", 11, -11)
MoneyDialog.solidBg:SetPoint("BOTTOMRIGHT", -11, 11)
MoneyDialog.solidBg:SetColorTexture(0.06, 0.05, 0.04, 0.98)
MoneyDialog:Hide()

local mdTitle = MoneyDialog:CreateFontString(nil, "OVERLAY", "GameFontNormal")
mdTitle:SetPoint("TOP", 0, -14)
mdTitle:SetText(L.GOLD_DIALOG_TITLE)

local function CreateCoinBox(parent, texturePath, xOffset)
    local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    box:SetSize(42, 20)
    box:SetPoint("TOPLEFT", parent, "TOPLEFT", xOffset, -42)
    box:SetAutoFocus(false)
    box:SetNumeric(true)
    box:SetMaxLetters(4)

    local icon = parent:CreateTexture(nil, "OVERLAY")
    icon:SetSize(14, 14)
    icon:SetPoint("LEFT", box, "RIGHT", 3, 0)
    icon:SetTexture(texturePath)

    return box
end

local goldBox = CreateCoinBox(MoneyDialog, "Interface\\MoneyFrame\\UI-GoldIcon", 24)
local silverBox = CreateCoinBox(MoneyDialog, "Interface\\MoneyFrame\\UI-SilverIcon", 96)
local copperBox = CreateCoinBox(MoneyDialog, "Interface\\MoneyFrame\\UI-CopperIcon", 168)

goldBox:SetScript("OnTabPressed", function() silverBox:SetFocus() end)
silverBox:SetScript("OnTabPressed", function() copperBox:SetFocus() end)
copperBox:SetScript("OnTabPressed", function() goldBox:SetFocus() end)

local acceptBtn = CreateFrame("Button", nil, MoneyDialog, "UIPanelButtonTemplate")
acceptBtn:SetSize(90, 22)
acceptBtn:SetPoint("BOTTOMLEFT", 24, 16)
acceptBtn:SetText(L.ACCEPT)
acceptBtn:SetScript("OnClick", function()
    local g = tonumber(goldBox:GetText()) or 0
    local s = tonumber(silverBox:GetText()) or 0
    local c = tonumber(copperBox:GetText()) or 0
    RequestMoneyFromBot(g, s, c)
    MoneyDialog:Hide()
end)

local cancelBtn = CreateFrame("Button", nil, MoneyDialog, "UIPanelButtonTemplate")
cancelBtn:SetSize(90, 22)
cancelBtn:SetPoint("BOTTOMRIGHT", -24, 16)
cancelBtn:SetText(L.CANCEL)
cancelBtn:SetScript("OnClick", function()
    MoneyDialog:Hide()
end)

local COLS = 10
local SLOT_SIZE = 37
local SLOT_SPACING = 4
local MAX_SLOTS = 140
local BAG_BAR_HEIGHT = 36
local GRID_WIDTH = COLS * SLOT_SIZE + (COLS - 1) * SLOT_SPACING

local BagFrame = CreateFrame("Frame", "BotinventorySyncBagFrame", UIParent, "ButtonFrameTemplate")
ns.BagFrame = BagFrame
-- Ширина: 14px слева + 406px сетка + 12px справа = 432px (идеально ровные ~7px до внутренней рамки с обеих сторон)
BagFrame:SetSize(GRID_WIDTH + 26, 380)
BagFrame:SetPoint("CENTER", 150, 0)
BagFrame:SetMovable(true)
BagFrame:EnableMouse(true)
BagFrame:RegisterForDrag("LeftButton")
BagFrame:SetScript("OnDragStart", BagFrame.StartMoving)
BagFrame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    BotinventorySyncDB.bagPoint = { point, "UIParent", relPoint, x, y }
end)
BagFrame:SetScript("OnHide", function()
    if ContextMenu:IsShown() then ContextMenu:Hide() end
    if ns.UpdateWidgetSelection then ns.UpdateWidgetSelection() end
end)
BagFrame:SetClampedToScreen(true)
BagFrame:Hide()

if ButtonFrameTemplate_HidePortrait then
    ButtonFrameTemplate_HidePortrait(BagFrame)
end

local refreshBtn = CreateFrame("Button", nil, BagFrame, "UIPanelButtonTemplate")
refreshBtn:SetSize(75, 20)
refreshBtn:SetPoint("TOPRIGHT", -28, -2)
refreshBtn:SetText(L.REFRESH)
refreshBtn:SetScript("OnClick", function()
    RefreshActiveBotDelayed(0)
end)

-- Полоска 4 надетых сумок: подняли на 4px вверх (-24 вместо -30), чтобы иконки стояли строго по центру серой шапки
local EquippedBagsBar = CreateFrame("Frame", nil, BagFrame)
EquippedBagsBar:SetSize(GRID_WIDTH, BAG_BAR_HEIGHT)
EquippedBagsBar:SetPoint("TOPLEFT", BagFrame, "TOPLEFT", 14, -24)

local eqBagsLabel = EquippedBagsBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
eqBagsLabel:SetPoint("LEFT", 2, 0)
eqBagsLabel:SetText(L.EQUIPPED_BAGS)
local timeoutWarnText = EquippedBagsBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
timeoutWarnText:SetPoint("RIGHT", EquippedBagsBar, "RIGHT", -2, 0)
timeoutWarnText:SetJustifyH("RIGHT")
timeoutWarnText:SetText(L.WARN_TIMEOUT)
timeoutWarnText:Hide()

local equippedBagButtons = {}
local EQ_BAG_SIZE = 30

for i = 1, 4 do
    local bBtn = CreateFrame("ItemButton", "BotinventorySyncEqBagSlot" .. i, EquippedBagsBar)
    bBtn:SetSize(EQ_BAG_SIZE, EQ_BAG_SIZE)
    bBtn:SetPoint("LEFT", eqBagsLabel, "RIGHT", 10 + (i - 1) * (EQ_BAG_SIZE + 6), 0)

    -- Подгоняем встроенную рамку ItemButton ровно под уменьшенный размер 30x30
    local norm = bBtn:GetNormalTexture()
    if norm then
        norm:ClearAllPoints()
        norm:SetPoint("CENTER")
        norm:SetSize(EQ_BAG_SIZE * 1.65, EQ_BAG_SIZE * 1.65)
    end
    if bBtn.IconBorder then
        bBtn.IconBorder:ClearAllPoints()
        bBtn.IconBorder:SetAllPoints(bBtn)
    end

    bBtn.emptyBg = bBtn:CreateTexture(nil, "BACKGROUND")
    bBtn.emptyBg:SetAllPoints()
    bBtn.emptyBg:SetColorTexture(0.05, 0.05, 0.05, 0.5)

    bBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    bBtn:SetScript("OnDragStart", nil)
    bBtn:SetScript("OnReceiveDrag", nil)

    bBtn:SetScript("OnEnter", function(self)
        local data = self.itemData
        if not data then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if data.itemID then
            GameTooltip:SetItemByID(data.itemID)
        else
            GameTooltip:SetText("|cff" .. data.colorHex .. data.name .. "|r")
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|cff00ff00" .. L.TIP_EQUIPPED_BAG .. "|r", 1, 1, 1)
        GameTooltip:Show()
    end)

    bBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    bBtn:SetScript("OnClick", function(self, button)
        local data = self.itemData
        if not data then return end
        if button == "RightButton" then
            ShowItemContextMenu(self, data, true)
        elseif button == "LeftButton" and IsShiftKeyDown() then
            if data.itemID then
                local _, link = SafeGetItemInfo(data.itemID)
                if link then ChatEdit_InsertLink(link) return end
            end
            ChatEdit_InsertLink("|cff" .. data.colorHex .. "[" .. data.name .. "]|r")
        end
    end)

    equippedBagButtons[i] = bBtn
end

local SlotsContainer = CreateFrame("Frame", nil, BagFrame)
SlotsContainer:SetPoint("TOPLEFT", BagFrame, "TOPLEFT", 14, -(28 + BAG_BAR_HEIGHT))
SlotsContainer:SetPoint("BOTTOMRIGHT", BagFrame, "BOTTOMRIGHT", -12, 28)

local slotButtons = {}

for i = 1, MAX_SLOTS do
    local btn = CreateFrame("ItemButton", "BotinventorySyncSlot" .. i, SlotsContainer)
    btn:SetSize(SLOT_SIZE, SLOT_SIZE)

    local row = math.floor((i - 1) / COLS)
    local col = (i - 1) % COLS
    btn:SetPoint("TOPLEFT", col * (SLOT_SIZE + SLOT_SPACING), -row * (SLOT_SIZE + SLOT_SPACING))

    btn.emptyBg = btn:CreateTexture(nil, "BACKGROUND")
    btn.emptyBg:SetAllPoints()
    btn.emptyBg:SetColorTexture(0.05, 0.05, 0.05, 0.5)

    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:SetScript("OnDragStart", nil)
    btn:SetScript("OnReceiveDrag", nil)

    btn:SetScript("OnEnter", function(self)
        local data = self.itemData
        if not data then return end

        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if data.itemID then
            GameTooltip:SetItemByID(data.itemID)
        else
            GameTooltip:SetText("|cff" .. data.colorHex .. data.name .. "|r")
            GameTooltip:AddLine(L.ID_NOT_CACHED, 0.6, 0.6, 0.6, true)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|cff00ff00" .. L.TIP_ITEM_ACTIONS .. "|r", 1, 1, 1)
        GameTooltip:Show()

    end)

    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    btn:SetScript("OnClick", function(self, button)
        local data = self.itemData
        if not data then return end
        if button == "RightButton" then
            ShowItemContextMenu(self, data, false)
        elseif button == "LeftButton" then
            if ContextMenu:IsShown() then ContextMenu:Hide() end
            if IsShiftKeyDown() then
                if data.itemID then
                    local _, link = SafeGetItemInfo(data.itemID)
                    if link then ChatEdit_InsertLink(link) return end
                end
                ChatEdit_InsertLink("|cff" .. data.colorHex .. "[" .. data.name .. "]|r")
            else
                RequestItemFromBot(data)
            end
        end
    end)

    btn:Hide()
    slotButtons[i] = btn
end
ns.slotButtons = slotButtons

local LoadingOverlayText = SlotsContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
LoadingOverlayText:SetPoint("CENTER", SlotsContainer, "CENTER", 0, 10)
LoadingOverlayText:Hide()
ns.LoadingOverlayText = LoadingOverlayText


---------------------------------------БЛОК-5---------------------------------------


local FreeSlotsText = BagFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
FreeSlotsText:SetPoint("BOTTOMLEFT", BagFrame, "BOTTOMLEFT", 14, 8)
FreeSlotsText:SetText(L.FREE_SLOTS_INIT)

local MoneyBtn = CreateFrame("Button", nil, BagFrame)
MoneyBtn:SetSize(160, 20)
MoneyBtn:SetPoint("BOTTOMRIGHT", BagFrame, "BOTTOMRIGHT", -12, 5)

local MoneyText = MoneyBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
MoneyText:SetPoint("RIGHT", 0, 0)
MoneyText:SetJustifyH("RIGHT")

MoneyBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText(L.BOT_GOLD)
    GameTooltip:AddLine("|cff00ff00" .. L.TIP_REQUEST_GOLD .. "|r", 1, 1, 1)
    GameTooltip:Show()
end)
MoneyBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
MoneyBtn:SetScript("OnClick", function()
    if not state.activeBot then return end
    goldBox:SetText("")
    silverBox:SetText("")
    copperBox:SetText("")
    MoneyDialog:Show()
    goldBox:SetFocus()
end)

function ns.UpdateBagUI()
    if state.scanningBot == nil or #state.rawItems > 0 then
        LoadingOverlayText:Hide()
    end
    if state.timedOut then
        timeoutWarnText:Show()
    else
        timeoutWarnText:Hide()
    end

    local showEqBar = not BotinventorySyncDB or BotinventorySyncDB.showEquippedBags ~= false
    local activeBarHeight = showEqBar and BAG_BAR_HEIGHT or 0

    if showEqBar then
        EquippedBagsBar:Show()
        SlotsContainer:ClearAllPoints()
        SlotsContainer:SetPoint("TOPLEFT", BagFrame, "TOPLEFT", 14, -(28 + BAG_BAR_HEIGHT))
        SlotsContainer:SetPoint("BOTTOMRIGHT", BagFrame, "BOTTOMRIGHT", -12, 28)
    else
        EquippedBagsBar:Hide()
        SlotsContainer:ClearAllPoints()
        SlotsContainer:SetPoint("TOPLEFT", BagFrame, "TOPLEFT", 14, -28)
        SlotsContainer:SetPoint("BOTTOMRIGHT", BagFrame, "BOTTOMRIGHT", -12, 28)
    end

    for i = 1, 4 do
        local bBtn = equippedBagButtons[i]
        local bagItem = state.equippedBagItems[i]
        if bagItem then
            bBtn.itemData = bagItem
            local quality = COLOR_TO_QUALITY[bagItem.colorHex] or 1
            local texture = "Interface\\Icons\\INV_Misc_Bag_08"
            local link = nil
            if bagItem.itemID then
                local _, itemLink, itemQuality, _, _, _, _, _, _, itemTexture = SafeGetItemInfo(bagItem.itemID)
                local directIcon = SafeGetItemIcon(bagItem.itemID)
                if itemTexture or directIcon then
                    texture = itemTexture or directIcon
                end
                if itemQuality then quality = itemQuality end
                link = itemLink
            end
            SetItemButtonTexture(bBtn, texture)
            SetItemButtonQuality(bBtn, quality, link)
            bBtn:SetAlpha(1.0)
        else
            bBtn.itemData = nil
            SetItemButtonTexture(bBtn, nil)
            SetItemButtonQuality(bBtn, nil)
            bBtn:SetAlpha(0.5)
        end
    end

    local cols = (BotinventorySyncDB and BotinventorySyncDB.bagCols) or COLS
    local gridWidth = cols * SLOT_SIZE + (cols - 1) * SLOT_SPACING
    BagFrame:SetWidth(gridWidth + 26)
    EquippedBagsBar:SetWidth(gridWidth)

    local displayFree = math.max(0, state.freeSlots - GetKeyringOffset())
    local totalSlots = state.totalBagSlots
    if totalSlots < 16 then
        totalSlots = #state.parsedItems + displayFree
    end
    if totalSlots < 16 then totalSlots = 16 end
    if totalSlots > MAX_SLOTS then totalSlots = MAX_SLOTS end

    local rows = math.ceil(totalSlots / cols)
    local gridHeight = rows * SLOT_SIZE + math.max(0, rows - 1) * SLOT_SPACING
    local newHeight = 28 + activeBarHeight + gridHeight + 29
    BagFrame:SetHeight(newHeight)

    SetBagTitle(string.format(L.BAG_TITLE, state.activeShortName or ""))
    FreeSlotsText:SetText(string.format(L.FREE_SLOTS, displayFree, totalSlots))

    local moneyStr = string.format(
        "%d|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t %d|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:2:0|t %d|TInterface\\MoneyFrame\\UI-CopperIcon:12:12:2:0|t",
        state.gold, state.silver, state.copper
    )
    MoneyText:SetText(moneyStr)

    for i = 1, MAX_SLOTS do
        local btn = slotButtons[i]
        local row = math.floor((i - 1) / cols)
        local col = (i - 1) % cols
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", col * (SLOT_SIZE + SLOT_SPACING), -row * (SLOT_SIZE + SLOT_SPACING))

        if i <= totalSlots then
            btn:Show()
            local item = state.parsedItems[i]
            if item then
                btn.itemData = item
                local quality = COLOR_TO_QUALITY[item.colorHex] or 1
                local texture = "Interface\\Icons\\INV_Misc_QuestionMark"
                local link = nil

                if item.itemID then
                    local _, itemLink, itemQuality, _, _, _, _, _, _, itemTexture = SafeGetItemInfo(item.itemID)
                    local directIcon = SafeGetItemIcon(item.itemID)
                    if itemTexture or directIcon then
                        texture = itemTexture or directIcon
                    end
                    if itemQuality then
                        quality = itemQuality
                    end
                    link = itemLink
                end

                SetItemButtonTexture(btn, texture)
                SetItemButtonCount(btn, item.count)
                SetItemButtonQuality(btn, quality, link)
                btn:SetAlpha(1.0)
            else
                btn.itemData = nil
                SetItemButtonTexture(btn, nil)
                SetItemButtonCount(btn, 0)
                SetItemButtonQuality(btn, nil)
                btn:SetAlpha(0.75)
            end
        else
            btn:Hide()
        end
    end
end

local Widget = CreateFrame("Frame", "BotinventorySyncWidget", UIParent, "BackdropTemplate")
Widget:SetSize(166, 46)
Widget:SetPoint("TOP", 0, -60)
Widget:SetMovable(true)
Widget:EnableMouse(true)
Widget:RegisterForDrag("LeftButton")
Widget:SetClampedToScreen(true)
Widget:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 }
})
Widget:SetBackdropColor(0.08, 0.08, 0.08, 0.85)
Widget:SetBackdropBorderColor(0.6, 0.5, 0.2, 1)

Widget:SetScript("OnDragStart", function(self)
    if not BotinventorySyncDB.locked then
        self:StartMoving()
    end
end)
Widget:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    BotinventorySyncDB.widgetPoint = { point, "UIParent", relPoint, x, y }
end)

local botButtons = {}

for i = 1, 4 do
    local btn = CreateFrame("Button", "BotinventorySyncPartyBtn" .. i, Widget)
    btn:SetSize(34, 34)
    btn:SetPoint("LEFT", Widget, "LEFT", 8 + (i - 1) * 38, 0)

    btn.icon = btn:CreateTexture(nil, "ARTWORK")
    btn.icon:SetAllPoints()
    btn.icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")

    btn.border = btn:CreateTexture(nil, "OVERLAY")
    btn.border:SetSize(58, 58)
    btn.border:SetPoint("CENTER")
    btn.border:SetTexture("Interface\\Buttons\\UI-Quickslot2")

    btn.activeGlow = btn:CreateTexture(nil, "OVERLAY")
    btn.activeGlow:SetAllPoints()
    btn.activeGlow:SetTexture("Interface\\Buttons\\CheckButtonHilight")
    btn.activeGlow:SetBlendMode("ADD")
    btn.activeGlow:Hide()

    btn:RegisterForClicks("LeftButtonUp")
    btn:RegisterForDrag("LeftButton")
    btn:SetScript("OnDragStart", function()
        if not BotinventorySyncDB.locked then
            Widget:StartMoving()
        end
    end)
    btn:SetScript("OnDragStop", function()
        Widget:StopMovingOrSizing()
        local point, _, relPoint, x, y = Widget:GetPoint()
        BotinventorySyncDB.widgetPoint = { point, "UIParent", relPoint, x, y }
    end)

    btn:SetScript("OnClick", function(self)
        if self.unit and UnitExists(self.unit) then
            local n, r = UnitName(self.unit)
            local full = r and r ~= "" and (n .. "-" .. r) or n
            if BagFrame:IsShown() and state.activeBot == full then
                BagFrame:Hide()
                state.activeBot = nil
                state.activeShortName = nil
                ns.UpdateWidgetSelection()
            else
                ns.RequestBotInventory(self.unit)
            end
        end
    end)

        btn:SetScript("OnEnter", function(self)
        if self.unit and UnitExists(self.unit) then
            local name = UnitName(self.unit)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText(name or L.BOT_FALLBACK)
            GameTooltip:AddLine(L.TIP_WIDGET_OPEN, 0.2, 1, 0.2)
            GameTooltip:AddLine(L.TIP_WIDGET_MOVE, 0.7, 0.7, 0.7)
            GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    botButtons[i] = btn
end

function ns.UpdateWidgetSelection()
    for i = 1, 4 do
        local btn = botButtons[i]
        if btn.unit and UnitExists(btn.unit) and BagFrame:IsShown() then
            local n, r = UnitName(btn.unit)
            local full = r and r ~= "" and (n .. "-" .. r) or n
            if full == state.activeBot then
                btn.activeGlow:Show()
            else
                btn.activeGlow:Hide()
            end
        else
            btn.activeGlow:Hide()
        end
    end
end

local function UpdatePartyWidget()
    local hasMembers = false
    for i = 1, 4 do
        local unit = "party" .. i
        local btn = botButtons[i]
        if UnitExists(unit) then
            hasMembers = true
            btn.unit = unit
            btn:Show()
            SetPortraitTexture(btn.icon, unit)
            btn.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        else
            btn.unit = nil
            btn:Hide()
        end
    end

    if hasMembers then
        Widget:Show()
    else
        Widget:Hide()
        BagFrame:Hide()
    end
    ns.UpdateWidgetSelection()
end


---------------------------------------БЛОК-6---------------------------------------


---------------------------------------------------------------------------
-- ПРИМЕНЕНИЕ НАСТРОЕК ВИДЖЕТА И КНОПКА НАСТРОЕК В РЮКЗАКЕ
---------------------------------------------------------------------------

function ns.ApplyWidgetSettings()
    if not BotinventorySyncDB then return end
    local isVert = BotinventorySyncDB.widgetVertical
    local scale = BotinventorySyncDB.widgetScale or 1.0

    Widget:SetScale(scale)
    if isVert then
        Widget:SetSize(46, 166)
    else
        Widget:SetSize(166, 46)
    end

    for i = 1, 4 do
        local btn = botButtons[i]
        btn:ClearAllPoints()
        if isVert then
            btn:SetPoint("TOP", Widget, "TOP", 0, -8 - (i - 1) * 38)
        else
            btn:SetPoint("LEFT", Widget, "LEFT", 8 + (i - 1) * 38, 0)
        end
    end
end

local settingsGearBtn = CreateFrame("Button", nil, BagFrame)
settingsGearBtn:SetSize(18, 18)
settingsGearBtn:SetPoint("RIGHT", refreshBtn, "LEFT", -4, 0)
settingsGearBtn:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton")
settingsGearBtn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
settingsGearBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText(L.OPT_BTN_TIP)
    GameTooltip:Show()
end)
settingsGearBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
settingsGearBtn:SetScript("OnClick", function()
    if ns.OpenSettingsPanel then
        ns.OpenSettingsPanel()
    end
end)

---------------------------------------------------------------------------
-- ПАНЕЛЬ НАСТРОЕК АДДОНА (ESC -> ПАРАМЕТРЫ -> МОДИФИКАЦИИ)
---------------------------------------------------------------------------

local OptionsPanel = CreateFrame("Frame", "BotinventorySyncOptionsPanel", UIParent)
OptionsPanel.name = "BotinventorySync"

local optTitle = OptionsPanel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
optTitle:SetPoint("TOPLEFT", 16, -16)
optTitle:SetText(L.OPT_TITLE)

local optSub = OptionsPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
optSub:SetPoint("TOPLEFT", optTitle, "BOTTOMLEFT", 0, -6)
optSub:SetText(L.OPT_SUBTITLE)

local function CreateCheckbox(parent, label, tooltipText, x, y, getter, setter)
    local cb = CreateFrame("CheckButton", nil, parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", x, y)
    cb.Text:SetText(label)
    cb.tooltipText = tooltipText
    cb:SetScript("OnShow", function(self)
        self:SetChecked(getter())
    end)
    cb:SetScript("OnClick", function(self)
        setter(self:GetChecked() and true or false)
    end)
    return cb
end

-- Секция 1: Рюкзак бота
local sec1 = OptionsPanel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
sec1:SetPoint("TOPLEFT", 16, -68)
sec1:SetText(L.OPT_SEC_BAG)

CreateCheckbox(OptionsPanel, L.OPT_KEYRING, L.OPT_KEYRING_TIP, 16, -90,
    function() return BotinventorySyncDB.excludeKeyring end,
    function(val)
        BotinventorySyncDB.excludeKeyring = val
        RebuildVisibleItems()
        if BagFrame:IsShown() then ns.UpdateBagUI() end
    end
)

CreateCheckbox(OptionsPanel, L.OPT_SHOW_EQ_BAGS, L.OPT_SHOW_EQ_BAGS_TIP, 16, -118,
    function() return BotinventorySyncDB.showEquippedBags ~= false end,
    function(val)
        BotinventorySyncDB.showEquippedBags = val
        if BagFrame:IsShown() then ns.UpdateBagUI() end
    end
)

CreateCheckbox(OptionsPanel, L.OPT_AUTO_REFRESH, L.OPT_AUTO_REFRESH_TIP, 16, -146,
    function() return BotinventorySyncDB.autoRefresh ~= false end,
    function(val)
        BotinventorySyncDB.autoRefresh = val
    end
)

local colsLabel = OptionsPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
colsLabel:SetPoint("TOPLEFT", 20, -180)
colsLabel:SetText(L.OPT_BAG_COLS)

local colChoices = { 8, 10, 12 }
local colBtns = {}
for idx, cVal in ipairs(colChoices) do
    local b = CreateFrame("Button", nil, OptionsPanel, "UIPanelButtonTemplate")
    b:SetSize(44, 22)
    b:SetPoint("LEFT", colsLabel, "RIGHT", 12 + (idx - 1) * 50, 0)
    b:SetText(tostring(cVal))
    b:SetScript("OnClick", function()
        BotinventorySyncDB.bagCols = cVal
        for _, other in ipairs(colBtns) do
            other:SetEnabled(true)
        end
        b:Disable()
        if BagFrame:IsShown() then ns.UpdateBagUI() end
    end)
    colBtns[idx] = b
end

local timeoutSlider = CreateFrame("Slider", "BotinventorySyncTimeoutSlider", OptionsPanel, "OptionsSliderTemplate")
timeoutSlider:SetPoint("TOPLEFT", 20, -222)
timeoutSlider:SetWidth(220)
timeoutSlider:SetMinMaxValues(5, 30)
timeoutSlider:SetValueStep(1)
timeoutSlider:SetObeyStepOnDrag(true)
timeoutSlider.Low:SetText("5s")
timeoutSlider.High:SetText("30s")

timeoutSlider:SetScript("OnValueChanged", function(self, value)
    local rounded = math.floor(value + 0.5)
    BotinventorySyncDB.scanTimeout = rounded
    self.Text:SetText(string.format(L.OPT_SCAN_TIMEOUT, rounded))
end)

-- Секция 2: Виджет группы
local sec2 = OptionsPanel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
sec2:SetPoint("TOPLEFT", 16, -268)
sec2:SetText(L.OPT_SEC_WIDGET)

CreateCheckbox(OptionsPanel, L.OPT_LOCK_WIDGET, L.OPT_LOCK_WIDGET_TIP, 16, -290,
    function() return BotinventorySyncDB.locked end,
    function(val)
        BotinventorySyncDB.locked = val
    end
)

CreateCheckbox(OptionsPanel, L.OPT_VERT_WIDGET, L.OPT_VERT_WIDGET_TIP, 16, -318,
    function() return BotinventorySyncDB.widgetVertical end,
    function(val)
        BotinventorySyncDB.widgetVertical = val
        ns.ApplyWidgetSettings()
    end
)

local scaleSlider = CreateFrame("Slider", "BotinventorySyncScaleSlider", OptionsPanel, "OptionsSliderTemplate")
scaleSlider:SetPoint("TOPLEFT", 20, -366)
scaleSlider:SetWidth(220)
scaleSlider:SetMinMaxValues(0.8, 1.5)
scaleSlider:SetValueStep(0.05)
scaleSlider:SetObeyStepOnDrag(true)
scaleSlider.Low:SetText("80%")
scaleSlider.High:SetText("150%")

scaleSlider:SetScript("OnValueChanged", function(self, value)
    local rounded = math.floor(value * 20 + 0.5) / 20
    BotinventorySyncDB.widgetScale = rounded
    self.Text:SetText(string.format(L.OPT_WIDGET_SCALE, math.floor(rounded * 100 + 0.5)))
    ns.ApplyWidgetSettings()
end)

-- Секция 3: База предметов и сброс
local sec3 = OptionsPanel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
sec3:SetPoint("TOPLEFT", 16, -412)
sec3:SetText(L.OPT_SEC_DB)

local dbCountText = OptionsPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
dbCountText:SetPoint("TOPLEFT", 20, -435)

OptionsPanel:SetScript("OnShow", function()
    local curCols = (BotinventorySyncDB and BotinventorySyncDB.bagCols) or 10
    for idx, cVal in ipairs(colChoices) do
        if cVal == curCols then colBtns[idx]:Disable() else colBtns[idx]:Enable() end
    end
    local tm = (BotinventorySyncDB and BotinventorySyncDB.scanTimeout) or 10
    timeoutSlider:SetValue(tm)
    timeoutSlider.Text:SetText(string.format(L.OPT_SCAN_TIMEOUT, tm))

    local sc = (BotinventorySyncDB and BotinventorySyncDB.widgetScale) or 1.0
    scaleSlider:SetValue(sc)
    scaleSlider.Text:SetText(string.format(L.OPT_WIDGET_SCALE, math.floor(sc * 100 + 0.5)))

    local count = 0
    if BotinventorySyncDB and BotinventorySyncDB.localeMaps then
        local map = BotinventorySyncDB.localeMaps[GetLocale()]
        if map then
            for _ in pairs(map) do count = count + 1 end
        end
    end
    dbCountText:SetText(string.format(L.OPT_CACHED_COUNT, GetLocale(), count))
end)

local function RebuildDatabase()
    local loc = GetLocale()
    BotinventorySyncDB.localeMaps[loc] = {}
    BotinventorySyncDB.localeBuilt[loc] = false
    StartLocaleMapBuilder()
    print(L.MSG_REBUILD_START)
end

local function ResetWindowPositions()
    Widget:ClearAllPoints()
    Widget:SetPoint("TOP", 0, -60)
    BagFrame:ClearAllPoints()
    BagFrame:SetPoint("CENTER", 150, 0)
    BotinventorySyncDB.widgetPoint = { "TOP", "UIParent", "TOP", 0, -60 }
    BotinventorySyncDB.bagPoint = { "CENTER", "UIParent", "CENTER", 150, 0 }
    print(L.MSG_POS_RESET)
end

local rebuildBtn = CreateFrame("Button", nil, OptionsPanel, "UIPanelButtonTemplate")
rebuildBtn:SetSize(210, 24)
rebuildBtn:SetPoint("TOPLEFT", 18, -458)
rebuildBtn:SetText(L.OPT_REBUILD_DB)
rebuildBtn:SetScript("OnClick", RebuildDatabase)

local resetPosBtn = CreateFrame("Button", nil, OptionsPanel, "UIPanelButtonTemplate")
resetPosBtn:SetSize(210, 24)
resetPosBtn:SetPoint("LEFT", rebuildBtn, "RIGHT", 12, 0)
resetPosBtn:SetText(L.OPT_RESET_POS)
resetPosBtn:SetScript("OnClick", ResetWindowPositions)

local settingsCategoryID = nil
if Settings and Settings.RegisterCanvasLayoutCategory then
    local category = Settings.RegisterCanvasLayoutCategory(OptionsPanel, OptionsPanel.name)
    Settings.RegisterAddOnCategory(category)
    settingsCategoryID = category:GetID()
elseif InterfaceOptions_AddCategory then
    InterfaceOptions_AddCategory(OptionsPanel)
end

function ns.OpenSettingsPanel()
    if Settings and Settings.OpenToCategory and settingsCategoryID then
        Settings.OpenToCategory(settingsCategoryID)
    elseif InterfaceOptionsFrame_OpenToCategory then
        InterfaceOptionsFrame_OpenToCategory(OptionsPanel)
        InterfaceOptionsFrame_OpenToCategory(OptionsPanel)
    end
end

---------------------------------------------------------------------------
-- СОБЫТИЯ И СЛЭШ-КОМАНДЫ
---------------------------------------------------------------------------

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("GROUP_ROSTER_UPDATE")
eventFrame:RegisterEvent("UNIT_PORTRAIT_UPDATE")
eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventFrame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
eventFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
eventFrame:RegisterEvent("TRADE_TARGET_ITEM_CHANGED")
eventFrame:RegisterEvent("BAG_UPDATE")
eventFrame:RegisterEvent("TRADE_CLOSED")

eventFrame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" and arg1 == addonName then
        BotinventorySyncDB = BotinventorySyncDB or {}
        for k, v in pairs(defaults) do
            if BotinventorySyncDB[k] == nil then
                BotinventorySyncDB[k] = v
            end
        end
        BotinventorySyncDB.localeMaps = BotinventorySyncDB.localeMaps or {}
        BotinventorySyncDB.localeBuilt = BotinventorySyncDB.localeBuilt or {}
        BotinventorySyncDB.equippedBags = BotinventorySyncDB.equippedBags or {}

        Widget:ClearAllPoints()
        Widget:SetPoint(unpack(BotinventorySyncDB.widgetPoint))

        BagFrame:ClearAllPoints()
        BagFrame:SetPoint(unpack(BotinventorySyncDB.bagPoint))

        ns.ApplyWidgetSettings()
        UpdatePartyWidget()
    elseif event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_ENTERING_WORLD" then
        UpdatePartyWidget()
        if event == "PLAYER_ENTERING_WORLD" then
            StartLocaleMapBuilder()
            C_Timer.After(0.5, SaveCurrentPlayerBags)
        end
    elseif event == "PLAYER_EQUIPMENT_CHANGED" then
        SaveCurrentPlayerBags()
    elseif event == "UNIT_PORTRAIT_UPDATE" then
        if arg1 and arg1:find("^party") then
            UpdatePartyWidget()
        end
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        if arg1 then
            local name = SafeGetItemInfo(arg1)
            if name then
                local map = GetLocaleMap()
                map[name] = arg1
                if BotinventorySyncDB then
                    BotinventorySyncDB.itemCache[name] = arg1
                end
            end
            if BagFrame:IsShown() then
                for _, item in ipairs(state.rawItems) do
                    if not item.itemID and GetLocaleMap()[item.name] then
                        item.itemID = GetLocaleMap()[item.name]
                    end
                end
                RebuildVisibleItems()
                ns.UpdateBagUI()
            end
        end
    elseif event == "TRADE_TARGET_ITEM_CHANGED" then
        if arg1 then
            local link = GetTradeTargetItemLink(arg1)
            LearnItemFromLink(link)
        end
    elseif event == "BAG_UPDATE" then
        SaveCurrentPlayerBags()
        if arg1 and arg1 >= 0 and arg1 <= 4 then
            local numSlots = (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerNumSlots(arg1))
                or (GetContainerNumSlots and GetContainerNumSlots(arg1)) or 0
            for slot = 1, numSlots do
                local link
                if C_Container and C_Container.GetContainerItemLink then
                    link = C_Container.GetContainerItemLink(arg1, slot)
                elseif C_Container and C_Container.GetContainerItemInfo then
                    local info = C_Container.GetContainerItemInfo(arg1, slot)
                    link = info and info.hyperlink
                elseif GetContainerItemLink then
                    link = GetContainerItemLink(arg1, slot)
                end
                if link then
                    LearnItemFromLink(link)
                end
            end
        end
    elseif event == "TRADE_CLOSED" then
        if not BotinventorySyncDB or BotinventorySyncDB.autoRefresh ~= false then
            RefreshActiveBotDelayed(0.5)
        end
    end
end)

SLASH_BOTINVENTORYSYNC1 = "/bis"
SlashCmdList["BOTINVENTORYSYNC"] = function(msg)
    msg = msg and msg:lower():trim() or ""
    if msg == "lock" then
        BotinventorySyncDB.locked = not BotinventorySyncDB.locked
        print(BotinventorySyncDB.locked and L.MSG_LOCKED or L.MSG_UNLOCKED)
    elseif msg == "reset" then
        ResetWindowPositions()
    elseif msg == "rebuild" then
        RebuildDatabase()
    else
        ns.OpenSettingsPanel()
    end
end