-- Spell helpers for the cat skills window: names, energy costs, the
-- spellbook, spell text and damage read from that text. Shared via ns.

local _, ns = ...
local _, class = UnitClass("player")
if class ~= "DRUID" then return end

local ENERGY = (Enum and Enum.PowerType and Enum.PowerType.Energy) or 3

-- Spell name and icon, working on both the new (C_Spell) and old API.
local function SpellName(id)
    if C_Spell and C_Spell.GetSpellInfo then
        local info = C_Spell.GetSpellInfo(id)
        if info then return info.name, info.iconID end
    elseif GetSpellInfo then
        local name, _, icon = GetSpellInfo(id)
        return name, icon
    end
end
ns.SpellName = SpellName

local function SpellCosts(id)
    if C_Spell and C_Spell.GetSpellPowerCost then
        return C_Spell.GetSpellPowerCost(id)
    elseif GetSpellPowerCost then
        return GetSpellPowerCost(id)
    end
end

function ns.EnergyCost(id)
    local ok, costs = pcall(SpellCosts, id)
    if not ok or not costs then return nil end
    for _, c in ipairs(costs) do
        if c.type == ENERGY or c.name == "ENERGY" then
            return c.cost or c.minCost
        end
    end
end

-- Every spell ID in the player's spellbook (new and old API).
function ns.SpellbookIDs()
    local ids = {}
    if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines then
        local bank = Enum.SpellBookSpellBank.Player
        for tab = 1, C_SpellBook.GetNumSpellBookSkillLines() do
            local line = C_SpellBook.GetSpellBookSkillLineInfo(tab)
            if line then
                for i = line.itemIndexOffset + 1, line.itemIndexOffset + line.numSpellBookItems do
                    local item = C_SpellBook.GetSpellBookItemInfo(i, bank)
                    if item and item.spellID and not item.isPassive then
                        ids[#ids + 1] = item.spellID
                    end
                end
            end
        end
    else
        for tab = 1, GetNumSpellTabs() do
            local _, _, offset, count = GetSpellTabInfo(tab)
            for i = offset + 1, offset + count do
                local kind, id = GetSpellBookItemInfo(i, BOOKTYPE_SPELL or "spell")
                if kind == "SPELL" and id then ids[#ids + 1] = id end
            end
        end
    end
    return ids
end

-- A hidden tooltip, used to read text the way the player sees it.
local scan = CreateFrame("GameTooltip", "DruidHelperScanTip", nil, "GameTooltipTemplate")

-- Calls scan[method](...) and returns the tooltip's text after the name
-- line, joined. With stopAtNextRank, the "Next Rank" part is left out.
function ns.ScanTooltip(method, stopAtNextRank, ...)
    if not scan[method] then return "" end
    scan:SetOwner(WorldFrame, "ANCHOR_NONE") -- a hidden tooltip can lose its owner
    scan:ClearLines()
    if not pcall(scan[method], scan, ...) then return "" end
    local parts = {}
    for i = 2, scan:NumLines() do -- line 1 is the name
        local line = _G["DruidHelperScanTipTextLeft" .. i]
        local t = line and line:GetText()
        if stopAtNextRank and t and t:find("^Next [Rr]ank") then break end
        if t then parts[#parts + 1] = t end
    end
    return table.concat(parts, " "), parts
end

-- A spell's description, or its tooltip text if there is none.
function ns.SpellText(id)
    local get = (C_Spell and C_Spell.GetSpellDescription) or GetSpellDescription
    local ok, text = false, nil
    if get then ok, text = pcall(get, id) end
    if ok and text and text ~= "" then return text end
    return ns.ScanTooltip("SetSpellByID", false, id)
end

-- Your average white hit right now, as on the character sheet. In cat form
-- this already includes attack power and damage bonuses.
-- ns.preview (set while hovering an item, see DruidHelper_ItemPreview.lua)
-- holds "what if" changes: { hit = extra white hit, crit = extra crit % }.
--
-- Out of cat form the game reports caster/bear numbers, which mean nothing
-- for cat skills. So while in cat form we remember the white hit, crit and
-- hit-per-AP (saved across sessions in DruidHelperCatStats) and use those
-- when you are in another form.
function ns.InCatForm()
    if not GetShapeshiftFormID then return true end
    return GetShapeshiftFormID() == (CAT_FORM or 1)
end

local function Plain(v) -- nil for numbers the game hides from addons
    if v == nil or (issecretvalue and issecretvalue(v)) then return nil end
    return v
end

local function ReadCatStats()
    local ok, lo, hi, _, _, _, _, pct = pcall(UnitDamage, "player")
    local ok2, crit = pcall(GetCritChance)
    local ok3, speed = pcall(UnitAttackSpeed, "player")
    lo, hi, pct = Plain(lo), Plain(hi), Plain(pct)
    crit, speed = Plain(crit), Plain(speed)
    if not (ok and ok2 and ok3 and lo and hi and crit and speed) then return end
    return { hit = (lo + hi) / 2, crit = crit, perAP = speed / 14 * (pct or 1) }
end

local function SaveCatStats()
    if not ns.InCatForm() then return end
    local s = ReadCatStats()
    if s then DruidHelperCatStats = s end
end

-- Cat form numbers: live in cat form, remembered otherwise or when the game
-- hides them (in combat). nil if you haven't been in cat form yet.
-- Second value: true if remembered.
function ns.CatStats()
    if ns.InCatForm() then
        local s = ReadCatStats()
        if s then return s, false end
    end
    return DruidHelperCatStats, DruidHelperCatStats ~= nil
end

do
    local f = CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "UPDATE_SHAPESHIFT_FORM",
            "PLAYER_EQUIPMENT_CHANGED", "COMBAT_RATING_UPDATE" }) do
        pcall(f.RegisterEvent, f, e)
    end
    f:RegisterUnitEvent("UNIT_DAMAGE", "player")
    f:RegisterUnitEvent("UNIT_STATS", "player")
    f:RegisterUnitEvent("UNIT_AURA", "player")
    f:SetScript("OnEvent", SaveCatStats)
end

local function WeaponHit()
    local s = ns.CatStats()
    if s then return s.hit + (ns.preview and ns.preview.hit or 0) end
end

-- The game has no damage API, so read it from the spell's text, which
-- already includes your rank. Returns a short label like "225% wpn +54",
-- the estimated total damage of one use, and the part of it from the
-- direct hit (the part that can crit; a bleed can't).
function ns.Damage(id)
    local d, wpn = ns.SpellText(id):gsub(",", ""), WeaponHit() -- "1,234" -> "1234"
    -- damage over time (Rake: hit + bleed, Pounce: bleed only)
    local hit, dot, sec = d:match("(%d+) damage and an additional (%d+) damage over (%d+) sec")
    if hit then return hit .. " + " .. dot .. "/" .. sec .. "s", hit + dot, tonumber(hit) end
    dot, sec = d:match("(%d+) damage over (%d+) sec")
    if dot then return dot .. "/" .. sec .. "s", tonumber(dot), 0 end
    -- weapon based: "225% damage plus 54", "115% weapon damage",
    -- "200% normal damage", "27 additional damage", "damage increased by 27".
    -- Each % or number must sit next to the word "damage", so other numbers
    -- in the text (chances, slows, durations) are not picked up.
    local pct = tonumber(d:match("(%d+)%% damage") or d:match("(%d+)%% %a+ damage"))
    local add = tonumber(d:match("damage plus (%d+)") or d:match("(%d+) additional damage")
        or d:match("damage[%a ]- by (%d+)%f[^%d%%]"))
    local total
    if pct then
        total = wpn and wpn * pct / 100 + (add or 0)
        return pct .. "% wpn" .. (add and (" +" .. add) or ""), total, total
    end
    if add then
        total = wpn and wpn + add
        return "wpn +" .. add, total, total
    end
    if d:lower():find("weapon damage") then return "wpn", wpn, wpn end
    -- plain number: "causing 27 damage"
    hit = d:match("(%d+) damage")
    return hit or "-", tonumber(hit), tonumber(hit)
end

-- Finishers list damage per combo point in their text, e.g.
--   "5 points: 194-210"  (Ferocious Bite)
--   "5 points: 138 damage over 12 sec"  (Rip)
-- Returns the label and average total for the highest combo point line,
-- plus a table of average damage for each combo point count { [1] = 58, ... }.
function ns.FinisherDamage(id)
    local d = ns.SpellText(id):gsub(",", "")
    local avg, cp, lo, hi = {}, nil, nil, nil
    -- one combo point line at a time; accepts "1 point: 50-66",
    -- "1 combo point: 50 - 66", "1 point - 98 damage", "1 pt: 98", ...
    local function Read(n, rest)
        n = tonumber(n)
        if not n or n < 1 or n > 5 or avg[n] then return end
        local a, b = rest:match("^(%d+)%s*%-%s*(%d+)")
        if not a then a, b = rest:match("^(%d+)%s+to%s+(%d+)") end
        if not a then a, b = rest:match("^(%d+)"), "" end
        if not a then return end
        avg[n] = b ~= "" and (a + b) / 2 or tonumber(a)
        if not cp or n > cp then cp, lo, hi = n, a, b end
    end
    for line in d:gmatch("[^\r\n]+") do
        Read(line:match("(%d)%s+[%a ]-p[oin]*ts?%s*[:%-]?%s*(.+)$"))
    end
    -- text without line breaks (all on one line)
    for n, rest in d:gmatch("(%d)%s+[%a ]-p[oin]*ts?%s*[:%-]?%s*(%d[^\r\n]*)") do
        Read(n, rest)
    end
    if not cp then return "-", nil, avg end
    if hi ~= "" then return lo .. "-" .. hi, avg[cp], avg end
    local sec = d:match(cp .. " points?: %d+ damage over (%d+) sec")
    return lo .. (sec and ("/" .. sec .. "s") or ""), avg[cp], avg
end

-- Builders with no direct hit (only a bleed) can't crit on use.
local NO_HIT = { ["Pounce"] = true }
do local p = SpellName(9005) if p then NO_HIT[p] = true end end

-- Crit chance (in %) of one use: your melee crit chance from the character
-- sheet; 0 for skills with no direct hit.
function ns.CritChance(skill)
    if NO_HIT[skill] then return 0 end
    local s = ns.CatStats()
    if s then return s.crit + (ns.preview and ns.preview.crit or 0) end
end
