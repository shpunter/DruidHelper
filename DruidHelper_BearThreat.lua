-- /bearthreat: measures how much threat each of your skills really makes.
--
-- The game tells addons your exact threat on a mob
-- (UnitDetailedThreatSituation, 5th value), but not which skill made it,
-- and this client does not let addons read the combat log. So while you
-- fight, we read your threat on your target every frame and group each
-- change with the spells you cast just before it:
--   * one spell in the group  -> the threat change is that spell's
--   * several different ones  -> "Mixed" (not split, so no guessing)
--   * no cast at all          -> auto attacks, bleed ticks and the like
-- A cast that misses counts as a use with 0 threat, as in a real fight.
-- /bearthreat reset clears the numbers.

local _, ns = ...
local _, class = UnitClass("player")
if class ~= "DRUID" then return end

local SpellName = ns.SpellName
local RAGE = (Enum and Enum.PowerType and Enum.PowerType.Rage) or 1

local NOCAST = "No cast (auto attacks, bleeds)"
local MIXED = "Mixed (several at once)"
local SPECIAL = { [MIXED] = true }

-- name -> { uses, threat, id }
local stats = {}
local function Add(name, uses, threat, id)
    local s = stats[name]
    if not s then s = { uses = 0, threat = 0 }; stats[name] = s end
    s.uses = s.uses + uses
    s.threat = s.threat + threat
    if id then s.id = id end
end

-- Grouping -----------------------------------------------------------------
-- A group is the casts of one moment plus the threat change that followed.
local SETTLE = 0.3 -- after the threat changes, wait this long for more
local GIVE_UP = 1.5 -- a cast with no threat change (miss) closes after this

local group -- { casts = { [name] = { n, id } }, delta, changed, start, lastChange }
local Refresh -- set below, redraws the window

local function CloseGroup()
    local g = group
    group = nil
    if not g then return end
    local names = {}
    for name in pairs(g.casts) do names[#names + 1] = name end
    if #names == 0 then
        if g.delta ~= 0 then Add(NOCAST, 1, g.delta) end
    elseif #names == 1 then
        local c = g.casts[names[1]]
        Add(names[1], c.n, g.delta, c.id)
    else
        Add(MIXED, 1, g.delta)
    end
    if Refresh then Refresh() end
end

local function OpenGroup()
    group = { casts = {}, delta = 0, changed = false, start = GetTime() }
    return group
end

local function OnCast(id)
    local name = SpellName(id)
    if not name then return end
    -- a new cast after the last one's threat arrived starts a new group
    if group and group.changed and next(group.casts) then CloseGroup() end
    local g = group or OpenGroup()
    local c = g.casts[name]
    if not c then c = { n = 0, id = id }; g.casts[name] = c end
    c.n = c.n + 1
end

-- Threat reading -----------------------------------------------------------
-- The target's GUID is hidden ("secret") in combat and can't be compared,
-- so a target change is caught by PLAYER_TARGET_CHANGED instead.
local lastThreat, targetChanged

local function Plain(v) -- nil for numbers the game hides from addons
    if type(v) ~= "number" or (issecretvalue and issecretvalue(v)) then return nil end
    return v
end

local function ReadThreat()
    if not UnitExists("target") then return end
    local ok, _, _, _, _, value = pcall(UnitDetailedThreatSituation, "player", "target")
    if ok then return Plain(value) end
end

local function Poll()
    if targetChanged then
        CloseGroup()
        targetChanged, lastThreat = false, ReadThreat()
        return
    end
    local now = GetTime()
    local value = ReadThreat()
    if value and lastThreat and value ~= lastThreat then
        local g = group or OpenGroup()
        g.delta = g.delta + (value - lastThreat)
        g.changed, g.lastChange = true, now
    end
    if value then lastThreat = value end
    if group then
        if group.changed and now - group.lastChange >= SETTLE then CloseGroup()
        elseif not group.changed and now - group.start >= GIVE_UP then CloseGroup() end
    end
end

local driver = CreateFrame("Frame")
driver:RegisterEvent("PLAYER_REGEN_DISABLED")
driver:RegisterEvent("PLAYER_TARGET_CHANGED")
driver:RegisterEvent("PLAYER_REGEN_ENABLED")
driver:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
driver:SetScript("OnEvent", function(_, event, _, _, spellID)
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        spellID = Plain(spellID)
        if spellID and driver:GetScript("OnUpdate") then OnCast(spellID) end
    elseif event == "PLAYER_TARGET_CHANGED" then
        targetChanged = true
    elseif event == "PLAYER_REGEN_DISABLED" then
        targetChanged = true
        driver:SetScript("OnUpdate", Poll)
    else -- left combat: finish the last group, then stop polling
        Poll()
        CloseGroup()
        driver:SetScript("OnUpdate", nil)
    end
end)

-- Rage costs and icons, read from the spellbook by name --------------------
local function RageCosts()
    local cost, icon = {}, {}
    local get = (C_Spell and C_Spell.GetSpellPowerCost) or GetSpellPowerCost
    for _, id in ipairs(ns.SpellbookIDs()) do
        local name, tex = SpellName(id)
        if name then
            icon[name] = tex
            local ok, costs = pcall(get, id)
            if ok and costs then
                for _, c in ipairs(costs) do
                    if c.type == RAGE or c.name == "RAGE" then
                        cost[name] = c.cost or c.minCost
                    end
                end
            end
        end
    end
    return cost, icon
end

-- The window -----------------------------------------------------------------
local ROW_H, PAD, WIDTH, TOP = 22, 16, 640, 44
local COLUMNS = { -- right to left
    { key = "share", width = 70, head = "Share" },
    { key = "perRage", width = 90, head = "Threat/Rage" },
    { key = "rage", width = 50, head = "Rage" },
    { key = "avg", width = 90, head = "Avg threat" },
    { key = "uses", width = 50, head = "Uses" },
}

local win = CreateFrame("Frame", "DruidHelperBearThreat", UIParent, "BackdropTemplate")
win:SetSize(WIDTH, 120)
win:SetPoint("CENTER")
win:SetFrameStrata("DIALOG")
win:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
})
win:SetMovable(true)
win:EnableMouse(true)
win:RegisterForDrag("LeftButton")
win:SetScript("OnDragStart", win.StartMoving)
win:SetScript("OnDragStop", win.StopMovingOrSizing)
win:SetClampedToScreen(true)
win:Hide()
tinsert(UISpecialFrames, win:GetName()) -- Escape closes it

local title = win:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOP", 0, -16)
title:SetText("Bear Threat per Skill")

local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

local reset = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
reset:SetSize(70, 20)
reset:SetPoint("TOPLEFT", 16, -14)
reset:SetText("Reset")

local empty = win:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
empty:SetPoint("TOP", 0, -TOP - 30)
empty:SetText("Nothing measured yet. Fight something with it targeted.")

local note = win:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
note:SetPoint("BOTTOMLEFT", PAD, 14)
note:SetPoint("BOTTOMRIGHT", -PAD, 14)
note:SetJustifyH("LEFT")
note:SetText("Threat as the game reports it. Measured on your target only; Swipe's other targets are not counted.")

local head = CreateFrame("Frame", nil, win)
head:SetSize(WIDTH - PAD * 2, 20)
head:SetPoint("TOPLEFT", PAD, -TOP)
do
    local line = head:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(0.75, 0.6, 0.35, 0.8)
    line:SetHeight(1)
    line:SetPoint("BOTTOMLEFT", 0, 2)
    line:SetPoint("BOTTOMRIGHT", 0, 2)
    local name = head:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    name:SetPoint("BOTTOMLEFT", 0, 5)
    name:SetText("Skill")
    local x = 0
    for _, col in ipairs(COLUMNS) do
        local fs = head:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        fs:SetPoint("BOTTOMRIGHT", -x, 5)
        fs:SetText(col.head)
        x = x + col.width
    end
end

local rows = {}
local function GetRow(i)
    if rows[i] then return rows[i] end
    local r = CreateFrame("Frame", nil, win)
    r:SetSize(WIDTH - PAD * 2, ROW_H)
    r:SetPoint("TOPLEFT", PAD, -(TOP + 24 + (i - 1) * ROW_H))
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(18, 18)
    r.icon:SetPoint("LEFT")
    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
    r.cells = {}
    local x = 0
    for _, col in ipairs(COLUMNS) do
        local fs = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        fs:SetJustifyH("RIGHT")
        fs:SetWidth(col.width)
        fs:SetPoint("RIGHT", -x, 0)
        r.cells[col.key] = fs
        x = x + col.width
    end
    rows[i] = r
    return r
end

local function Fmt(v, digits)
    if not v then return "-" end
    return string.format("%." .. (digits or 0) .. "f", v)
end

function Refresh()
    if not win:IsShown() then return end
    local cost, icon = RageCosts()
    local list, total = {}, 0
    for name, s in pairs(stats) do
        list[#list + 1] = { name = name, s = s }
        total = total + s.threat
    end
    table.sort(list, function(a, b)
        local sa, sb = SPECIAL[a.name] or a.name == NOCAST, SPECIAL[b.name] or b.name == NOCAST
        if sa ~= sb then return not sb end
        return a.s.threat > b.s.threat
    end)
    for i, e in ipairs(list) do
        local r, s, name = GetRow(i), e.s, e.name
        local tex = icon[name] or (s.id and select(2, SpellName(s.id)))
        if name == NOCAST then tex = "Interface\\Icons\\INV_Misc_MonsterClaw_04" end
        r.icon:SetTexture(tex or "Interface\\Icons\\INV_Misc_QuestionMark")
        r.name:SetText(name)
        r.name:SetTextColor(SPECIAL[name] and 0.6 or 1, SPECIAL[name] and 0.6 or 1, SPECIAL[name] and 0.6 or 1)
        local avg = s.uses > 0 and s.threat / s.uses or nil
        local rage = cost[name]
        r.cells.uses:SetText(s.uses)
        r.cells.avg:SetText(Fmt(avg))
        r.cells.rage:SetText(rage and rage > 0 and rage or "-")
        r.cells.perRage:SetText(rage and rage > 0 and avg and Fmt(avg / rage, 1) or "-")
        r.cells.share:SetText(total > 0 and Fmt(s.threat / total * 100) .. "%" or "-")
        r:Show()
    end
    for i = #list + 1, #rows do rows[i]:Hide() end
    empty:SetShown(#list == 0)
    win:SetHeight(TOP + 24 + math.max(#list, 2) * ROW_H + 40)
end

win:SetScript("OnShow", Refresh)
reset:SetScript("OnClick", function()
    wipe(stats)
    Refresh()
end)

SLASH_BEARTHREAT1 = "/bearthreat"
SlashCmdList.BEARTHREAT = function(msg)
    if msg and msg:lower():match("^%s*reset") then
        wipe(stats)
        print("|cffff7d0aDruid Helper:|r bear threat numbers cleared.")
        Refresh()
        return
    end
    win:SetShown(not win:IsShown())
end
