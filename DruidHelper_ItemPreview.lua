-- Item preview: hover an item to see what it would change in the cat
-- skills tables without putting it on.
--
-- The hovered item's stats (read from its tooltip) minus the stats of the
-- item it would replace give a change in attack power and crit. Those turn
-- into a "what if" white hit and crit chance (ns.preview), which the damage
-- helpers in DruidHelper_Spells.lua add on top of your real numbers. Then:
--   * the item tooltip gets the change for every builder + finisher cycle
--   * an open /catskills window shows the new numbers, green if up, red if down
-- Moving off the item puts everything back.

local _, ns = ...
local _, class = UnitClass("player")
if class ~= "DRUID" then return end

-- Stat conversions in cat form (Classic rules). Change here if the server
-- differs. Agility -> crit and rating -> crit are read from the game when
-- it can tell us; these are the fallbacks.
local AP_PER_STR, AP_PER_AGI = 2, 1
local AGI_PER_CRIT, RATING_PER_CRIT = 20, 14
-- Armor and dodge: agility gives 2 armor; each defense skill point 0.04%
-- dodge. Agility -> dodge uses the same rate as agility -> crit (true for
-- druids in Classic).
local ARMOR_PER_AGI, DODGE_PER_DEFENSE, RATING_PER_DODGE = 2, 0.04, 12
local HP_PER_STA = 10

-- Which equipped slots an item would replace. Several lists = you choose
-- (rings, trinkets): the better one is shown.
local SLOTS = {
    INVTYPE_HEAD = { { 1 } }, INVTYPE_NECK = { { 2 } }, INVTYPE_SHOULDER = { { 3 } },
    INVTYPE_BODY = { { 4 } }, INVTYPE_CHEST = { { 5 } }, INVTYPE_ROBE = { { 5 } },
    INVTYPE_WAIST = { { 6 } }, INVTYPE_LEGS = { { 7 } }, INVTYPE_FEET = { { 8 } },
    INVTYPE_WRIST = { { 9 } }, INVTYPE_HAND = { { 10 } },
    INVTYPE_FINGER = { { 11 }, { 12 } }, INVTYPE_TRINKET = { { 13 }, { 14 } },
    INVTYPE_CLOAK = { { 15 } },
    INVTYPE_WEAPON = { { 16 } }, INVTYPE_WEAPONMAINHAND = { { 16 } },
    INVTYPE_2HWEAPON = { { 16, 17 } }, -- a two-hander also takes the off hand
    INVTYPE_WEAPONOFFHAND = { { 17 } }, INVTYPE_SHIELD = { { 17 } },
    INVTYPE_HOLDABLE = { { 17 } },
    INVTYPE_RANGED = { { 18 } }, INVTYPE_RANGEDRIGHT = { { 18 } },
    INVTYPE_THROWN = { { 18 } }, INVTYPE_RELIC = { { 18 } },
}

local function EquipLoc(link)
    local get = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if not get then return end
    local ok, _, _, _, loc = pcall(get, link)
    return ok and loc or nil
end

-- The part of an item link that says which item it is: item ID, enchant,
-- gems and random suffix ("of the Monkey"). Links of the same item can
-- differ in the rest (unique ID, level, spec), so that part is dropped.
local function ItemKey(link)
    local s = link and link:match("item:([%-%d:]*)")
    if not s then return link end
    local f = {}
    for v in (s .. ":"):gmatch("([^:]*):") do
        f[#f + 1] = (v == "" and "0") or v
        if #f == 7 then break end
    end
    return table.concat(f, ":")
end

-- True if you're wearing this item in any slot it can go in.
local function Worn(link, options)
    local key = ItemKey(link)
    for _, slots in ipairs(options) do
        for _, slot in ipairs(slots) do
            local cur = GetInventoryItemLink("player", slot)
            if cur and ItemKey(cur) == key then return true end
        end
    end
    return false
end

-- Stats that matter in cat form, read from an item's tooltip lines:
-- { str, agi, ap, crit (%), rating (crit rating) }. Set bonuses and
-- "Use:" / "Chance on hit:" effects are left out.
local function ReadStats(lines)
    local st = { str = 0, agi = 0, ap = 0, crit = 0, rating = 0,
                 armor = 0, dodge = 0, defense = 0, dodgeRating = 0,
                 sta = 0, hp = 0 }
    for _, line in ipairs(lines or {}) do
        local l = line:lower()
        if not (l:find("^%(%d+%) set") or l:find("^set:") or l:find("^use:")
                or l:find("chance on hit") or l:find("spell")) then
            local n = tonumber(l:match("([%+%-]%d+) strength"))
            if n then st.str = st.str + n end
            n = tonumber(l:match("([%+%-]%d+) agility"))
            if n then st.agi = st.agi + n end
            n = tonumber(l:match("([%+%-]%d+) all stats"))
            if n then st.str, st.agi, st.sta = st.str + n, st.agi + n, st.sta + n end
            n = tonumber(l:match("([%+%-]%d+) stamina"))
            if n then st.sta = st.sta + n end
            -- "+50 Health" (not "+5 health every 5 sec")
            n = tonumber(l:match("^%+(%d+) health$"))
            if n then st.hp = st.hp + n end
            -- attack power, including "in Cat, Bear, ... forms"; not ranged
            -- and not "when fighting Undead" and the like
            if not (l:find("ranged attack power") or l:find("when fighting")) then
                n = tonumber(l:match("([%+%-]%d+) attack power")
                    or l:match("attack power by (%d+)"))
                if n then st.ap = st.ap + n end
            end
            if l:find("critical strike rating") then
                n = tonumber(l:match("([%+]%d+) critical strike rating")
                    or l:match("critical strike rating by (%d+)"))
                if n then st.rating = st.rating + n end
            else
                n = tonumber(l:match("critical strike by (%d+)%%"))
                if n then st.crit = st.crit + n end
            end
            -- "45 Armor" (base) and "+40 Armor" (bonus); not armor penetration
            n = tonumber(l:match("^(%d+) armor") or l:match("^%+(%d+) armor")
                or l:match("increases armor by (%d+)"))
            if n then st.armor = st.armor + n end
            if l:find("dodge rating") then
                n = tonumber(l:match("%+(%d+) dodge rating")
                    or l:match("dodge rating by (%d+)"))
                if n then st.dodgeRating = st.dodgeRating + n end
            else
                n = tonumber(l:match("dodge an attack by (%d+)%%"))
                if n then st.dodge = st.dodge + n end
            end
            if not l:find("defense rating") then
                n = tonumber(l:match("defense %+(%d+)") or l:match("%+(%d+) defense"))
                if n then st.defense = st.defense + n end
            end
        end
    end
    return st
end

local function IsRed(fs)
    if not (fs and fs:IsShown() and fs:GetText()) then return false end
    local ok, r, g, b = pcall(fs.GetTextColor, fs)
    return ok and r and r > 0.9 and g < 0.3 and b < 0.3
end

-- True if the item set on the scan tooltip is one you can't wear. The game
-- paints the armor / weapon type red (right side: "Plate", "Shield", "Bow")
-- and a "Classes:" line red when you can't use it. A too-high level
-- requirement doesn't count: you may want to see gear for later.
local function ScannedUnusable()
    local scan = _G.DruidHelperScanTip
    for i = 2, scan and scan:NumLines() or 0 do
        if IsRed(_G["DruidHelperScanTipTextRight" .. i]) then return true end
        local left = _G["DruidHelperScanTipTextLeft" .. i]
        if IsRed(left) and left:GetText():find("^Classes:") then return true end
    end
    return false
end

-- Reads the item's stats, or nil if you can't wear it.
local function LinkStats(link)
    local _, lines = ns.ScanTooltip("SetHyperlink", false, link)
    if ScannedUnusable() then return nil end
    return ReadStats(lines)
end

-- Whether an equippable item is one you can't wear (cached; cleared when
-- you learn a weapon skill, see the watcher at the end).
local unusable = {}
local function Unusable(link)
    if unusable[link] == nil then
        local loc = EquipLoc(link)
        if not loc or loc == "" then
            unusable[link] = false
        else
            ns.ScanTooltip("SetHyperlink", false, link)
            unusable[link] = ScannedUnusable()
        end
    end
    return unusable[link]
end

local function SlotStats(slot)
    if not GetInventoryItemLink("player", slot) then return ReadStats() end
    local _, lines = ns.ScanTooltip("SetInventoryItem", false, "player", slot)
    return ReadStats(lines)
end

-- The game can hide some numbers from addons ("secret values"); comparing
-- or dividing one throws an error. Runs fn, and if it fails or the game
-- kept the number secret, gives back the fallback instead.
local function Safe(fn, fallback)
    local ok, v = pcall(fn)
    if not ok or v == nil then return fallback end
    if issecretvalue and issecretvalue(v) then return fallback end
    return v
end

-- Crit % from one point of agility / crit rating, from the game if it says.
local function CritPerAgi()
    return Safe(function()
        local c = GetCritChanceFromAgility("player")
        local _, agi = UnitStat("player", 2)
        if c > 0 and agi > 0 then return c / agi end
    end, 1 / AGI_PER_CRIT)
end

local function CritPerRating()
    return Safe(function()
        local r = GetCombatRating(CR_CRIT_MELEE)
        if r > 0 then return GetCombatRatingBonus(CR_CRIT_MELEE) / r end
    end, 1 / RATING_PER_CRIT)
end

local function DodgePerRating()
    return Safe(function()
        local r = GetCombatRating(CR_DODGE)
        if r > 0 then return GetCombatRatingBonus(CR_DODGE) / r end
    end, 1 / RATING_PER_DODGE)
end

-- White hit gained per attack power: AP / 14 per second of swing time,
-- times your damage % bonuses (the 7th thing UnitDamage returns).
-- Uses cat form numbers (remembered ones when you're in another form).
local function HitPerAP()
    local s = ns.CatStats()
    return s and s.perAP or 0
end

-- The change from swapping in `link` for the items in `slots`.
local function Change(newStats, slots)
    local d = {}
    for k, v in pairs(newStats) do d[k] = v end
    local names = {}
    for _, slot in ipairs(slots) do
        local old = SlotStats(slot)
        for k, v in pairs(old) do d[k] = d[k] - v end
        local link = GetInventoryItemLink("player", slot)
        if link then names[#names + 1] = link end
    end
    local ap = d.ap + d.str * AP_PER_STR + d.agi * AP_PER_AGI
    local perAgi = CritPerAgi()
    local crit = d.crit + d.agi * perAgi + d.rating * CritPerRating()
    local armor = d.armor + d.agi * ARMOR_PER_AGI
    local dodge = d.dodge + d.agi * perAgi + d.defense * DODGE_PER_DEFENSE
        + d.dodgeRating * DodgePerRating()
    local hp = d.hp + d.sta * HP_PER_STA
    return { ap = ap, crit = crit, armor = armor, dodge = dodge, hp = hp,
             hit = ap * HitPerAP(), names = names }
end

-- Cycle numbers with a given preview (nil = as you are now).
local function SummaryWith(preview)
    local keep = ns.preview
    ns.preview = preview
    local ok, out = pcall(ns.CycleSummary)
    ns.preview = keep
    return ok and out or {}
end

local function Average(summary)
    local sum = 0
    for _, c in ipairs(summary) do sum = sum + c.crit end
    return #summary > 0 and sum / #summary or 0
end

-- Works out the preview for one item link (cached until your gear or
-- stats change). Returns nil for items that change nothing here, and for
-- items you're wearing (hovering your own ring shouldn't compare it with
-- the other ring).
--
-- Gear, form and talent changes clear the cache at once. Stat and aura
-- changes, which come constantly in a group, only mark it stale, and a
-- stale cache is cleared at most every MIN_REFRESH seconds, so hovering
-- items in combat doesn't redo the work on every buff.
local MIN_REFRESH = 0.5
local cache, stale, clearedAt = {}, false, 0
local function Evaluate(link)
    if stale and GetTime() - clearedAt >= MIN_REFRESH then
        cache, stale, clearedAt = {}, false, GetTime()
    end
    if cache[link] ~= nil then return cache[link] or nil end
    local result = false
    local options = SLOTS[EquipLoc(link) or ""]
    local newStats = options and not Worn(link, options) and LinkStats(link)
    if newStats then
        -- an off-hand item while wearing a two-hander replaces both
        local main = GetInventoryItemLink("player", 16)
        local best, bestScore
        for _, slots in ipairs(options) do
            local s = slots
            if slots[1] == 17 and main and EquipLoc(main) == "INVTYPE_2HWEAPON" then
                s = { 16, 17 }
            end
            local c = Change(newStats, s)
            if c.ap ~= 0 or c.crit ~= 0 or c.armor ~= 0 or c.dodge ~= 0
                    or c.hp ~= 0 then
                c.after = SummaryWith(c)
                local score = Average(c.after)
                if not best or score > bestScore then best, bestScore = c, score end
            end
        end
        if best then
            best.before = SummaryWith(nil)
            result = best
        end
    end
    cache[link] = result
    return result or nil
end

local function Pct(after, before)
    return before > 0 and (after / before - 1) * 100 or 0
end

-- A signed number, green if up, red if down, white if no change.
local function Colored(fmt, v)
    local s = string.format(fmt, v)
    if tonumber(s:match("[%d%.]+")) == 0 then -- rounds to zero
        return "|cffffffff" .. string.format(fmt, 0) .. "|r"
    end
    return (v > 0 and "|cff40ff40" or "|cffff4040") .. s .. "|r"
end

local function AddLines(tip, c)
    tip:AddLine(" ")
    local vs = #c.names > 0 and (" vs " .. table.concat(c.names, ", ")) or ""
    tip:AddLine("Druid Helper" .. vs, 1, 0.82, 0)
    for _, row in ipairs({
        { "Attack power", "%+d", c.ap }, { "Crit", "%+.2f%%", c.crit },
        { "Armor", "%+d", c.armor }, { "Dodge", "%+.2f%%", c.dodge },
        { "Health", "%+d", c.hp },
    }) do
        local s = Colored(row[2], row[3])
        if not s:find("^|cffffffff") then -- skip changes that round to 0
            tip:AddDoubleLine(row[1], s, 1, 1, 1)
        end
    end
    local stats, remembered = ns.CatStats()
    if not stats then
        tip:AddLine("Shift to cat form once to see damage changes.", 0.6, 0.6, 0.6)
        return
    end
    if #c.after == 0 then return end
    tip:AddLine("Dmg/energy at 5 cp, crits counted"
        .. (remembered and " (last cat form)" or "") .. ":", 0.6, 0.6, 0.6)
    for i, a in ipairs(c.after) do
        local b = c.before[i]
        if b then
            local p = Pct(a.crit, b.crit)
            local r, g = p < 0 and 1 or 0.25, p > 0 and 1 or 0.25
            if p == 0 then r, g = 1, 1 end
            tip:AddDoubleLine(a.label,
                string.format("%.2f -> %.2f (%+.1f%%)", b.crit, a.crit, p),
                1, 1, 1, r, g, p == 0 and 1 or 0.25)
        end
    end
end

-- Hovering --------------------------------------------------------------
local shown -- the Evaluate result previewed in the window right now

-- A new result (a new item, or the same item worked out again after a
-- stat change) refreshes the window; the same result again does nothing.
local function SetPreview(c)
    if c == shown then return end
    shown = c
    ns.preview = c and { hit = c.hit, crit = c.crit } or nil
    if ns.CatSkillsRefresh then ns.CatSkillsRefresh() end
end

local seen = false -- an item was set on GameTooltip since it was last cleared

-- Red tooltip background for items you can't wear --------------------------
local tinted = {} -- tooltips we've painted red

local function DefaultColors()
    local bg, border = TOOLTIP_DEFAULT_BACKGROUND_COLOR, TOOLTIP_DEFAULT_COLOR
    return bg and bg.r or 0.09, bg and bg.g or 0.09, bg and bg.b or 0.19,
        border and border.r or 1, border and border.g or 1, border and border.b or 1
end

local function SetTipColors(tip, r, g, b, a, br, bg, bb)
    if tip.NineSlice and tip.NineSlice.SetCenterColor then
        pcall(tip.NineSlice.SetCenterColor, tip.NineSlice, r, g, b, a)
        pcall(tip.NineSlice.SetBorderColor, tip.NineSlice, br, bg, bb)
    end
    if tip.SetBackdropColor then
        pcall(tip.SetBackdropColor, tip, r, g, b, a)
        pcall(tip.SetBackdropBorderColor, tip, br, bg, bb)
    end
end

local function Tint(tip, on)
    if on then
        SetTipColors(tip, 0.45, 0.02, 0.02, 0.98, 1, 0.2, 0.2)
        tinted[tip] = true
    elseif tinted[tip] then
        local r, g, b, br, bg, bb = DefaultColors()
        SetTipColors(tip, r, g, b, 1, br, bg, bb)
        tinted[tip] = nil
    end
end

local function Untint(tip) Tint(tip, false) end
for _, tip in ipairs({ GameTooltip, ItemRefTooltip }) do
    if tip then
        pcall(tip.HookScript, tip, "OnTooltipCleared", Untint)
        pcall(tip.HookScript, tip, "OnHide", Untint)
    end
end

local function OnItem(tip)
    if tip ~= GameTooltip and tip ~= ItemRefTooltip then return end
    local _, link = tip:GetItem()
    if not link then return end
    Tint(tip, Unusable(link))
    local c = Evaluate(link)
    if c then AddLines(tip, c) end
    if tip == GameTooltip then
        seen = true
        SetPreview(c)
    end
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
        and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, OnItem)
else
    pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetItem", OnItem)
    if ItemRefTooltip then
        pcall(ItemRefTooltip.HookScript, ItemRefTooltip, "OnTooltipSetItem", OnItem)
    end
end

-- The tooltip is cleared before every new content; if no item follows in
-- the same frame (or it hides), stop previewing.
pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipCleared", function()
    seen = false
    if C_Timer and C_Timer.After then
        C_Timer.After(0, function() if not seen then SetPreview(nil) end end)
    end
end)
GameTooltip:HookScript("OnHide", function() SetPreview(nil) end)

-- Gear, form or talents changed: worked-out items are out of date now.
-- Stats changed: out of date soon (see Evaluate). A weapon skill learned:
-- red "can't wear" answers may have changed.
local CLEAR_NOW = {
    PLAYER_EQUIPMENT_CHANGED = true, UPDATE_SHAPESHIFT_FORM = true,
    CHARACTER_POINTS_CHANGED = true, TRAIT_CONFIG_UPDATED = true,
    SPELLS_CHANGED = true,
}
local watcher = CreateFrame("Frame")
for e in pairs(CLEAR_NOW) do pcall(watcher.RegisterEvent, watcher, e) end
pcall(watcher.RegisterEvent, watcher, "COMBAT_RATING_UPDATE")
pcall(watcher.RegisterEvent, watcher, "SKILL_LINES_CHANGED")
watcher:RegisterUnitEvent("UNIT_STATS", "player")
watcher:RegisterUnitEvent("UNIT_AURA", "player")
watcher:RegisterUnitEvent("UNIT_DAMAGE", "player")
watcher:SetScript("OnEvent", function(_, event)
    if event == "SKILL_LINES_CHANGED" then
        unusable = {}
    elseif CLEAR_NOW[event] then
        cache, stale = {}, false
    else
        stale = true
    end
end)
