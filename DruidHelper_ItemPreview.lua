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

-- Bear forms multiply the armor on your items (not armor from agility).
-- The % is read from the form's description; these are the fallbacks.
-- Dire Bear Form replaces Bear Form once learned. In bear, strength still
-- gives 2 attack power but agility gives none.
local BEAR_FORMS = {
    { id = 9634, pct = 360 }, -- Dire Bear Form
    { id = 5487, pct = 180 }, -- Bear Form
}
local BEAR_AP_PER_AGI = 0

-- Multiplier for item armor in your best bear form, e.g. 4.6; nil if you
-- don't know a bear form yet. Thick Hide is left out: on WoW Forever it
-- gives flat armor from level and defense skill, not a % of item armor.
local function BearArmorMult()
    for _, f in ipairs(BEAR_FORMS) do
        if IsPlayerSpell and IsPlayerSpell(f.id) then
            local text = ns.SpellText(f.id) or ""
            local pct = tonumber(text:match("[Aa]rmor contribution from items by (%d+)%%")
                or text:match("[Aa]rmor by (%d+)%%")) or f.pct
            return 1 + pct / 100
        end
    end
end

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

-- The item's equip slot ("INVTYPE_HEAD", "" if none) and class ID.
local function EquipLoc(link)
    local get = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if not get then return end
    local ok, _, _, _, loc, _, classID = pcall(get, link)
    if ok then return loc, classID end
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

-- Whether you have a skill (profession, lockpicking...) by its name.
-- Looks in the skill list, then the spellbook: professions are spells
-- there too, and the skill list hides the lines of a collapsed header.
local function KnowsSkill(name)
    local canTell = false
    if GetNumSkillLines and GetSkillLineInfo then
        canTell = true
        for i = 1, GetNumSkillLines() do
            if GetSkillLineInfo(i) == name then return true end
        end
    end
    if GetProfessions and GetProfessionInfo then
        canTell = true
        for _, p in pairs({ GetProfessions() }) do
            if GetProfessionInfo(p) == name then return true end
        end
    end
    local spell = (C_Spell and C_Spell.GetSpellInfo) or GetSpellInfo
    if spell then
        local ok, info = pcall(spell, name)
        if ok and info then return true end
    end
    return not canTell -- can't tell: don't mark anything
end

-- True if the item set on the scan tooltip needs a skill you haven't
-- learned at all ("Requires Tailoring (235)" without Tailoring). Too low
-- a skill level doesn't count: you may still level it up.
local function ScannedMissingSkill()
    local scan = _G.DruidHelperScanTip
    for i = 2, scan and scan:NumLines() or 0 do
        local fs = _G["DruidHelperScanTipTextLeft" .. i]
        local skill = IsRed(fs) and fs:GetText():match("^Requires (.-) %(%d+%)$")
        if skill and not KnowsSkill(skill) then return true end
    end
    return false
end

-- Whether an item is one you can't use: gear you can't wear, or a recipe
-- (or other item) needing a skill you haven't learned. Cached; cleared
-- when your skills change, see the watcher at the end.
local RECIPE_CLASS = (Enum and Enum.ItemClass and Enum.ItemClass.Recipe) or 9
local unusable = {}
local function Unusable(link)
    if type(link) == "number" then link = "item:" .. link end
    if type(link) ~= "string" then return false end
    if unusable[link] == nil then
        -- not loaded from the server yet: the tooltip would be empty, so
        -- ask again next time instead of remembering a wrong answer
        local get = (C_Item and C_Item.GetItemInfo) or GetItemInfo
        local ok, name = pcall(get, link)
        if not (ok and name) then return false end
        local loc, classID = EquipLoc(link)
        ns.ScanTooltip("SetHyperlink", false, link)
        -- a recipe shows the item it makes, whose "Mail" etc. can be red:
        -- only the profession counts for recipes
        if classID == RECIPE_CLASS or not loc or loc == "" then
            unusable[link] = ScannedMissingSkill()
        else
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
    -- bear: item armor multiplied by the form, agility armor as is
    local mult = BearArmorMult()
    local bear = mult and {
        armor = math.floor(d.armor * mult + d.agi * ARMOR_PER_AGI + 0.5),
        ap = d.ap + d.str * AP_PER_STR + d.agi * BEAR_AP_PER_AGI,
    }
    return { ap = ap, crit = crit, armor = armor, dodge = dodge, hp = hp,
             bear = bear, hit = ap * HitPerAP(), names = names, slots = slots }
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

-- Works out the previews for one item link (cached until your gear or
-- stats change): a list with one entry per slot choice (two for rings and
-- trinkets), the best one first. Returns nil for items that change
-- nothing here, and for items you're wearing (hovering your own ring
-- shouldn't compare it with the other ring).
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
        local list = {}
        for _, slots in ipairs(options) do
            local s = slots
            if slots[1] == 17 and main and EquipLoc(main) == "INVTYPE_2HWEAPON" then
                s = { 16, 17 }
            end
            local c = Change(newStats, s)
            -- rings and trinkets (two choices) always show both pairs, so
            -- "Use:" trinkets that change no stat can still be compared
            if #options > 1 or c.ap ~= 0 or c.crit ~= 0 or c.armor ~= 0
                    or c.dodge ~= 0 or c.hp ~= 0
                    or (c.bear and (c.bear.armor ~= 0 or c.bear.ap ~= 0)) then
                c.after = SummaryWith(c)
                c.score = Average(c.after)
                list[#list + 1] = c
            end
        end
        if #list > 0 then
            table.sort(list, function(a, b) return a.score > b.score end)
            local before = SummaryWith(nil)
            for _, c in ipairs(list) do c.before = before end
            result = list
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

-- Stat rows { label, format, value }; changes that round to 0 are skipped.
local function AddRows(tip, rows)
    for _, row in ipairs(rows) do
        local s = Colored(row[2], row[3])
        if not s:find("^|cffffffff") then
            tip:AddDoubleLine(row[1], s, 1, 1, 1)
        end
    end
end

-- Bear form numbers: armor, dodge, health, threat (attack power), crit.
local function AddTankLines(tip, c)
    if not c.bear then return end
    tip:AddLine("---tank---", 1, 0.82, 0)
    AddRows(tip, {
        { "Armor", "%+d", c.bear.armor }, { "Dodge", "%+.2f%%", c.dodge },
        { "Health", "%+d", c.hp }, { "Attack power", "%+d", c.bear.ap },
        { "Crit", "%+.2f%%", c.crit },
    })
end

-- Cat form numbers: attack power, crit, damage per energy.
local function AddDDLines(tip, c)
    tip:AddLine("---dd---", 1, 0.82, 0)
    AddRows(tip, {
        { "Attack power", "%+d", c.ap }, { "Crit", "%+.2f%%", c.crit },
        { "Armor", "%+d", c.armor },
    })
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

-- One comparison block; `best` marks the better of several choices.
local function AddLines(tip, c, best)
    tip:AddLine(" ")
    local vs = #c.names > 0 and (" vs " .. table.concat(c.names, ", "))
        or " vs empty slot"
    tip:AddDoubleLine("Druid Helper" .. vs, best and "best" or "",
        1, 0.82, 0, 0.25, 1, 0.25)
    AddDDLines(tip, c)
    AddTankLines(tip, c)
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

-- Red loot roll frames for items you can't wear ----------------------------
-- The game colors the roll frame's borders by item quality each time it
-- shows; this runs right after and paints them red instead when needed,
-- plus a red fill behind the frame like the tooltip's.
local rollFills = {}

local function RollFill(frame)
    if not rollFills[frame] then
        local t = frame:CreateTexture(nil, "BACKGROUND", nil, 7)
        t:SetPoint("TOPLEFT", 5, -5)
        t:SetPoint("BOTTOMRIGHT", -5, 5)
        t:SetColorTexture(0.45, 0.02, 0.02, 0.85)
        rollFills[frame] = t
    end
    return rollFills[frame]
end

local function TintRollFrame(frame)
    local ok, link = pcall(GetLootRollItemLink, frame.rollID)
    local on = (ok and link and Unusable(link)) == true
    RollFill(frame):SetShown(on)
    if not on then return end
    for _, border in pairs({ frame.Border, frame.IconFrame and frame.IconFrame.Border }) do
        if border and border.SetVertexColor then border:SetVertexColor(1, 0.2, 0.2) end
    end
    if frame.SetBackdropBorderColor then
        pcall(frame.SetBackdropBorderColor, frame, 1, 0.2, 0.2)
    end
end

for i = 1, NUM_GROUP_LOOT_FRAMES or 4 do
    local frame = _G["GroupLootFrame" .. i]
    if frame then pcall(frame.HookScript, frame, "OnShow", TintRollFrame) end
end

-- Red border on item buttons (bags, bank, merchant, buyback, loot...) -----
-- The game sets every item button's quality border through
-- SetItemButtonQuality; right after, it's made red for items you can't use.
-- The next call for that button puts the quality color back.
local function ButtonLink(button, item)
    if item then return item end
    if button.GetBagID and button.GetID and C_Container
            and C_Container.GetContainerItemLink then
        local ok, link = pcall(C_Container.GetContainerItemLink,
            button:GetBagID(), button:GetID())
        if ok then return link end
    end
end

if SetItemButtonQuality then
    hooksecurefunc("SetItemButtonQuality", function(button, quality, item)
        local border = button and button.IconBorder
        if not border then return end
        local link = ButtonLink(button, item)
        if not (link and Unusable(link)) then return end
        border:SetTexture("Interface\\Common\\WhiteIconFrame")
        border:SetVertexColor(1, 0.1, 0.1)
        border:Show()
    end)
end

-- Side-by-side pairs (rings, trinkets) -----------------------------------
-- One row per choice: [the equipped item] [the hovered item + the change
-- from swapping it in]. The game's own "Equipped" tooltips are hidden
-- meanwhile, since the rows already show them.
local GAP = 2
local PAIR_GAP = 20 -- between the two pairs
local pairTips = {}
local pairsShown = false
local Layout -- defined below

local function PairTip(i)
    if not pairTips[i] then
        local t = CreateFrame("GameTooltip", "DruidHelperPairTip" .. i, UIParent,
            "GameTooltipTemplate")
        t:SetFrameStrata("TOOLTIP")
        t:HookScript("OnSizeChanged", function() Layout() end)
        pairTips[i] = t
    end
    return pairTips[i]
end

local function HidePairs()
    pairsShown = false
    for _, t in pairs(pairTips) do t:Hide() end
end

-- The game's "Equipped" comparison tooltips next to GameTooltip.
local SHOPPING = {}
for i = 1, 3 do SHOPPING[#SHOPPING + 1] = _G["ShoppingTooltip" .. i] end

local function HideShopping(t) if pairsShown then t:Hide() end end
for _, t in ipairs(SHOPPING) do pcall(t.HookScript, t, "OnShow", HideShopping) end

local ICON_SIZE = 24

-- Puts the item's icon in front of the tooltip's title (item name).
local function AddIcon(tip, texture)
    local title = _G[tip:GetName() .. "TextLeft1"]
    local text = title and title:GetText()
    if not (texture and text) or text:find("^|T") then return end
    title:SetText(string.format("|T%s:%d|t   %s", texture, ICON_SIZE, text))
end

local function LinkIcon(link)
    local get = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
    local ok, tex = pcall(get, link)
    return ok and tex or nil
end

local function ShowEquipped(tip, slot)
    tip:SetOwner(UIParent, "ANCHOR_NONE")
    if GetInventoryItemLink("player", slot) then
        tip:SetInventoryItem("player", slot)
        AddIcon(tip, GetInventoryItemTexture("player", slot))
        tip:AddLine(" ")
        tip:AddLine("Equipped", 0.6, 0.6, 0.6)
    else
        tip:AddLine("Empty slot", 0.6, 0.6, 0.6)
    end
    tip:Show()
end

-- Puts `tip` beside `anchor`, lined up on `edge` ("TOP" or "BOTTOM"),
-- on the left or the right, `gap` (default GAP) away.
local function Beside(tip, anchor, edge, left, gap)
    gap = gap or GAP
    tip:ClearAllPoints()
    if left then
        tip:SetPoint(edge .. "RIGHT", anchor, edge .. "LEFT", -gap, 0)
    else
        tip:SetPoint(edge .. "LEFT", anchor, edge .. "RIGHT", gap, 0)
    end
end

-- A frame's size or position in screen units, whatever its scale.
local function Px(f, v) return (v or 0) * f:GetEffectiveScale() end

-- Pair 1 is GameTooltip itself (the best swap) with its equipped item,
-- pair 2 is the other swap with its equipped item. All four go in one
-- row, top-aligned, when the screen is wide enough:
--   old1 new1 | old2 new2   (pair 2 on the right)
--   old2 new2 | old1 new1   (both pairs on the left)
--   new1 old1 | new2 old2   (both pairs on the right)
-- Otherwise the pairs are stacked: see LayoutColumn.
local function LayoutRow(old1, old2, new2)
    local screen = Px(UIParent, UIParent:GetWidth())
    local roomL = Px(GameTooltip, GameTooltip:GetLeft())
    local roomR = screen - Px(GameTooltip, GameTooltip:GetRight())
    local w1 = Px(old1, old1:GetWidth()) + GAP
    local w2 = Px(old2, old2:GetWidth()) + GAP
    local wn = Px(new2, new2:GetWidth()) + PAIR_GAP
    if roomL >= w1 and roomR >= wn + w2 then
        Beside(old1, GameTooltip, "TOP", true)
        Beside(old2, GameTooltip, "TOP", false, PAIR_GAP)
        Beside(new2, old2, "TOP", false)
    elseif roomL >= w1 + wn + w2 then
        Beside(old1, GameTooltip, "TOP", true)
        Beside(new2, old1, "TOP", true, PAIR_GAP)
        Beside(old2, new2, "TOP", true)
    elseif roomR >= w1 + wn + w2 then
        Beside(old1, GameTooltip, "TOP", false)
        Beside(new2, old1, "TOP", false, PAIR_GAP)
        Beside(old2, new2, "TOP", false)
    else
        return false
    end
    return true
end

-- Row 1 is GameTooltip with its equipped item beside it: on the left, or
-- on the right when the screen edge is too close. Row 2 goes below, or
-- above when there isn't room below.
local function LayoutColumn(old1, old2, new2)
    local width = math.max(old1:GetWidth() or 0, old2:GetWidth() or 0)
    local left = (GameTooltip:GetLeft() or 0) - GAP - width >= 0
    local row1 = math.max(GameTooltip:GetHeight() or 0, old1:GetHeight() or 0)
    local row2 = math.max(new2:GetHeight() or 0, old2:GetHeight() or 0)
    local below = (GameTooltip:GetTop() or 0) - row1 - PAIR_GAP - row2 >= 0

    Beside(old1, GameTooltip, "TOP", left)
    new2:ClearAllPoints()
    if below then
        new2:SetPoint("TOPRIGHT", GameTooltip, "TOPRIGHT", 0, -(row1 + PAIR_GAP))
        Beside(old2, new2, "TOP", left)
    else
        new2:SetPoint("BOTTOMRIGHT", GameTooltip, "TOPRIGHT", 0, PAIR_GAP)
        Beside(old2, new2, "BOTTOM", left)
    end
end

function Layout()
    local old1, old2, new2 = pairTips[1], pairTips[2], pairTips[3]
    if not (pairsShown and old1 and old2 and new2) then return end
    if not LayoutRow(old1, old2, new2) then LayoutColumn(old1, old2, new2) end
end

-- Other addons can add lines to GameTooltip after us; lay out again when
-- it changes size, so nothing overlaps.
pcall(GameTooltip.HookScript, GameTooltip, "OnSizeChanged", function() Layout() end)

local function ShowPairs(link, list)
    pairsShown = true
    ShowEquipped(PairTip(1), list[1].slots[1])
    ShowEquipped(PairTip(2), list[2].slots[1])
    local new2 = PairTip(3)
    new2:SetOwner(UIParent, "ANCHOR_NONE")
    new2:SetHyperlink(link)
    AddIcon(new2, LinkIcon(link))
    AddLines(new2, list[2], false)
    new2:Show()
    Layout()
    -- GameTooltip's final height is known only once it has been drawn
    if C_Timer and C_Timer.After then C_Timer.After(0, Layout) end
    for _, t in ipairs(SHOPPING) do t:Hide() end
end

-- Tooltips that get an icon in front of the item name: hovered and linked
-- items, and the game's "Equipped" comparison tooltips.
local ICON_TIPS = { [GameTooltip] = true }
if ItemRefTooltip then ICON_TIPS[ItemRefTooltip] = true end
for _, t in ipairs(SHOPPING) do ICON_TIPS[t] = true end
for i = 1, 3 do
    local t = _G["ItemRefShoppingTooltip" .. i]
    if t then ICON_TIPS[t] = true end
end

local function OnItem(tip, data)
    if not ICON_TIPS[tip] then return end
    local link
    if tip.GetItem then
        local ok, _, l = pcall(tip.GetItem, tip)
        if ok then link = l end
    end
    -- some tooltips (comparison ones) can't say their item; the data the
    -- game passes along still can
    link = link or (type(data) == "table" and (data.hyperlink or data.id)) or nil
    -- data.id is a bare item ID (a number): make it a link string
    if type(link) == "number" then link = "item:" .. link end
    if type(link) ~= "string" then return end
    AddIcon(tip, LinkIcon(link))
    if tip ~= GameTooltip and tip ~= ItemRefTooltip then
        tip:Show() -- resize for the icon
        return
    end
    Tint(tip, Unusable(link))
    local list = Evaluate(link) or {}
    local paired = #list > 1
    -- "best" only when one choice is really better (Use: trinkets tie)
    local best = paired and list[1].score > list[2].score
    if tip == GameTooltip then
        -- the second choice gets its own row beside, not more lines here
        if list[1] then AddLines(tip, list[1], best) end
        if paired then ShowPairs(link, list) else HidePairs() end
        seen = true
        SetPreview(list[1])
    else
        for i, c in ipairs(list) do AddLines(tip, c, best and i == 1) end
    end
    tip:Show() -- resize for the icon and added lines
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
        and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, OnItem)
else
    for tip in pairs(ICON_TIPS) do
        pcall(tip.HookScript, tip, "OnTooltipSetItem", OnItem)
    end
end

-- The tooltip is cleared before every new content; if no item follows in
-- the same frame (or it hides), stop previewing.
pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipCleared", function()
    seen = false
    HidePairs()
    if C_Timer and C_Timer.After then
        C_Timer.After(0, function() if not seen then SetPreview(nil) end end)
    end
end)
GameTooltip:HookScript("OnHide", function()
    HidePairs()
    SetPreview(nil)
end)

-- Gear, form or talents changed: worked-out items are out of date now.
-- Stats changed: out of date soon (see Evaluate). A weapon skill learned:
-- red "can't wear" answers may have changed.
local function ClearNow() cache, stale = {}, false end
ns.OnTalentsChanged(ClearNow)

local CLEAR_NOW = { PLAYER_EQUIPMENT_CHANGED = true, UPDATE_SHAPESHIFT_FORM = true }
local watcher = CreateFrame("Frame")
for e in pairs(CLEAR_NOW) do watcher:RegisterEvent(e) end
pcall(watcher.RegisterEvent, watcher, "COMBAT_RATING_UPDATE")
pcall(watcher.RegisterEvent, watcher, "SKILL_LINES_CHANGED")
watcher:RegisterUnitEvent("UNIT_STATS", "player")
watcher:RegisterUnitEvent("UNIT_AURA", "player")
watcher:RegisterUnitEvent("UNIT_DAMAGE", "player")
watcher:SetScript("OnEvent", function(_, event)
    if event == "SKILL_LINES_CHANGED" then
        unusable = {}
    elseif CLEAR_NOW[event] then
        ClearNow()
    else
        stale = true
    end
end)
