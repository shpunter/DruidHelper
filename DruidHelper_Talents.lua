-- Talent values for the cat skills window (damage bonus, Blood Frenzy).
--
-- Spell descriptions can show wrong numbers on WoW Forever (Blood Frenzy's
-- says "0% chance to add a Combo Point" while the talent window shows
-- 100%), so the talent's own tooltip from the talent system (C_Traits) is
-- read first: rank, max rank and value per rank all come from there.
-- If that system is missing, a known talent spell (IsPlayerSpell) and its
-- description are used instead, at whatever rank you have.

local _, ns = ...
local _, class = UnitClass("player")
if class ~= "DRUID" then return end

-- Talents are found by spell ID (any rank, any language); the English name
-- is a fallback. Patterns read the % from the talent text, first match wins.
local SAVAGE_FURY = {
    name = "Savage Fury", ids = { 16998, 16999 },
    -- "Increases the damage caused by your Claw, Rake, ... abilities by 5%."
    patterns = { "by (%d+)%%" },
}
local BLOOD_FRENZY = {
    name = "Blood Frenzy", ids = { 16958, 16952, 16954 },
    -- the Rage chance is the same number; used when the first reads 0
    patterns = { "(%d+)%% chance to add", "(%d+)%% chance to gain" },
}
-- Talents that raise builder damage.
local DAMAGE_TALENTS = { SAVAGE_FURY }

-- { byID = {}, byName = {} } of { rank, maxRank, entryID } for every
-- talent in your active setup; nil until first needed.
local talents
-- talent def -> { now, full, text }, so tooltips are read once per reset
local values = {}

function ns.ResetTalents()
    talents, values = nil, {}
end

-- Talents can change: read again once spell data has loaded (a read made
-- right after login can come too early) and whenever talents are learned
-- or switched. SPELLS_CHANGED is the one that matters here: talents are
-- found as known spells. Other files hear about it through
-- ns.OnTalentsChanged(fn) instead of watching the same events.
local listeners = {}
function ns.OnTalentsChanged(fn) listeners[#listeners + 1] = fn end

do
    local f = CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "SPELLS_CHANGED",
            "CHARACTER_POINTS_CHANGED", "TRAIT_CONFIG_UPDATED",
            "ACTIVE_PLAYER_SPECIALIZATION_CHANGED", "PLAYER_TALENT_UPDATE" }) do
        pcall(f.RegisterEvent, f, e) -- unknown on this client: skipped
    end
    f:SetScript("OnEvent", function()
        ns.ResetTalents()
        for _, fn in ipairs(listeners) do fn() end
    end)
end

local function ReadTalents()
    local out = { byID = {}, byName = {} }
    if not (C_ClassTalents and C_Traits) then return out end
    local configID = C_ClassTalents.GetActiveConfigID()
    local config = configID and C_Traits.GetConfigInfo(configID)
    if not config then return out end
    for _, treeID in ipairs(config.treeIDs or {}) do
        for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
            local node = C_Traits.GetNodeInfo(configID, nodeID)
            local entryID = node and ((node.activeEntry and node.activeEntry.entryID)
                or (node.entryIDs and node.entryIDs[1]))
            local entry = entryID and C_Traits.GetEntryInfo(configID, entryID)
            local def = entry and entry.definitionID
                and C_Traits.GetDefinitionInfo(entry.definitionID)
            if def then
                local t = {
                    rank = node.currentRank or node.activeRank or 0,
                    maxRank = node.maxRanks or 1,
                    entryID = entryID,
                }
                if def.spellID then out.byID[def.spellID] = t end
                local name = def.overrideName or (def.spellID and ns.SpellName(def.spellID))
                if name then out.byName[name] = t end
            end
        end
    end
    return out
end

local function Talent(def)
    if not talents then
        local ok, t = pcall(ReadTalents)
        talents = ok and t or { byID = {}, byName = {} }
    end
    for _, id in ipairs(def.ids) do
        if talents.byID[id] then return talents.byID[id] end
    end
    if talents.byName[def.name] then return talents.byName[def.name] end
    -- no talent system: a learned talent spell, read from its description
    if IsPlayerSpell then
        for _, id in ipairs(def.ids) do
            if IsPlayerSpell(id) then return { rank = 1, maxRank = 1, spellID = id } end
        end
    end
end

-- The talent's text at a given rank, as the talent window shows it
-- (only that rank's part, not the "Next Rank" part).
local function TalentText(t, rank)
    if t.entryID then return ns.ScanTooltip("SetTraitEntry", true, t.entryID, rank) end
    return ns.SpellText(t.spellID)
end

-- First non-zero number a list of patterns finds in a text. A 0 is taken
-- as a misprint (see Blood Frenzy above) so the next pattern is tried.
local function ReadPct(text, patterns)
    for _, p in ipairs(patterns) do
        local m = text:match(p)
        local n = m and tonumber(m)
        if n and n > 0 then return n end
    end
end

-- A talent's value in % now and with all points, e.g. 5, 10, plus the text
-- it was read from. If the max rank text can't be read, ranks are assumed
-- to add equally.
local function TalentValues(def)
    local v = values[def]
    if v then return v.now, v.full, v.text end
    local now, full, text = 0, 0, ""
    local t = Talent(def)
    if t then
        local rank = math.max(t.rank, 1)
        text = TalentText(t, rank)
        local one = ReadPct(text, def.patterns)
        now = t.rank > 0 and one or 0
        if t.maxRank == rank then
            full = one
        else
            full = ReadPct(TalentText(t, t.maxRank), def.patterns)
        end
        if not full then full = one and one / rank * t.maxRank or now end
    end
    values[def] = { now = now, full = full, text = text }
    return now, full, text
end

-- Damage multiplier from talents for one skill, e.g. 1.05. With
-- maxed = true it assumes every talent for that skill has all its points.
-- A talent counts for a skill when its text names that skill.
function ns.TalentBonus(skill, maxed)
    local mult = 1
    for _, def in ipairs(DAMAGE_TALENTS) do
        local now, full, text = TalentValues(def)
        if text:find(skill, 1, true) then
            mult = mult * (1 + (maxed and math.max(now, full) or now) / 100)
        end
    end
    return mult
end

-- Chance (in %) that one use of a builder gives 2 combo points:
-- its crit chance x Blood Frenzy's chance at your rank.
function ns.TwoCpChance(skill)
    local crit = ns.CritChance(skill)
    if crit == 0 then return 0 end
    local pct = TalentValues(BLOOD_FRENZY)
    if pct == 0 then return 0 end
    if not crit then return nil end
    return crit * pct / 100
end
