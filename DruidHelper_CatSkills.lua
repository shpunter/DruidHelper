-- /catskills: lists every spell in your spellbook that costs energy
-- (the cat form abilities), with its icon, current energy cost and damage.
-- Costs are read from the game, so talents and ranks are reflected.
-- Spell reading lives in DruidHelper_Spells.lua, talents in DruidHelper_Talents.lua.

local _, ns = ...
local _, class = UnitClass("player")
if class ~= "DRUID" then return end

local SpellName = ns.SpellName

-- Skills left out of the list on purpose (by name, any language).
local HIDDEN = { ["Cower"] = true }
local cower = SpellName(8998) -- Cower, rank 1
if cower then HIDDEN[cower] = true end

-- Which group each skill belongs to, by its rank 1 spell ID (so it works
-- in any language). English names are a fallback for clients missing a spell.
local GROUP = {}
local function Mark(group, list)
    for id, english in pairs(list) do
        GROUP[english] = group
        local name = SpellName(id)
        if name then GROUP[name] = group end
    end
end
Mark("builder", {
    [1082] = "Claw", [1822] = "Rake", [5221] = "Shred", [6785] = "Ravage",
    [9005] = "Pounce", [33876] = "Mangle (Cat)",
})
Mark("finisher", {
    [1079] = "Rip", [22568] = "Ferocious Bite", [22570] = "Maim", [52610] = "Savage Roar",
})

local CLAW = SpellName(1082) or "Claw"

local function CollectCatSkills()
    -- keep one entry per spell name (the highest rank, listed last)
    local byName, order = {}, {}
    for _, id in ipairs(ns.SpellbookIDs()) do
        local cost = ns.EnergyCost(id)
        local name, icon = SpellName(id)
        if cost and cost > 0 and name and not HIDDEN[name] then
            if not byName[name] then order[#order + 1] = name end
            byName[name] = { name = name, icon = icon, cost = cost, id = id }
        end
    end
    local list = {}
    for _, name in ipairs(order) do list[#list + 1] = byName[name] end
    table.sort(list, function(a, b)
        if a.cost ~= b.cost then return a.cost < b.cost end
        return a.name < b.name
    end)
    return list
end

-- Layout ----------------------------------------------------------------
local ROW_H, PAD, WIDTH = 24, 16, 940 -- finisher cp columns set the width
local TOP, HEAD_H = 40, 22 -- room for the title; a section title plus its divider
local COST_W, MAX_CP = 50, 5 -- the energy column is always rightmost

-- The columns of each section, right to left after the energy column.
-- To add a column, add it here and return its text from the section's
-- CELLS function below.
local COLUMNS = {
    builder = {
        { key = "two", width = 90, head = "2 cp chance" }, -- chance one use gives 2 cp
        { key = "crit", width = 70, head = "Crit" },
        { key = "per", width = 90, head = "Dmg/Energy" },
        { key = "final", width = 90, head = "Total" },
        { key = "dmg", width = 110, head = "Damage", font = "GameFontHighlightSmall" },
    },
    -- one "damage per combo point / per energy" column per point count
    finisher = {},
    other = {},
}
for n = MAX_CP, 1, -1 do
    table.insert(COLUMNS.finisher, { key = "cp" .. n, width = 110, head = n .. "cp dmg cp/energy" })
end
table.insert(COLUMNS.finisher, { key = "final", width = 90, head = "Total (5 cp)" })
table.insert(COLUMNS.finisher, { key = "dmg", width = 110, head = "Damage (5 cp)", font = "GameFontHighlightSmall" })

-- full cycle: build from 0 to N cp with one builder, then the finisher;
-- the energy column shows the cycle's energy for 5 cp
COLUMNS.cycle = {}
for n = MAX_CP, 1, -1 do
    table.insert(COLUMNS.cycle, { key = "cp" .. n, width = 110, head = n .. "cp dmg/energy" })
end
table.insert(COLUMNS.cycle, { key = "final", width = 90, head = "Cycle (5 cp)" })
table.insert(COLUMNS.cycle, { key = "dmg", width = 110, head = "Builds (5 cp)", font = "GameFontHighlightSmall" })

-- "from" sections reuse another group's skills; "builder" names the
-- builder a cycle section uses
local SECTIONS = {
    { key = "builder", label = "Builders (add cp)" },
    { key = "finisher", label = "Finishers (use cp)" },
    { key = "cycle", from = "finisher", builder = CLAW, label = CLAW .. " + finisher" },
    { key = "cycle", from = "finisher", builder = SpellName(5221) or "Shred",
      label = (SpellName(5221) or "Shred") .. " + finisher" },
    { key = "other", label = "Other" },
}

-- Cell texts per section: skill -> { [column key] = text }.
local CELLS = {}

function CELLS.builder(s)
    local label, base = ns.Damage(s.id)
    local total = base and base * ns.TalentBonus(s.name)
    local final = total and string.format("%d", total) or "-"
    local per = total and string.format("%.1f", total / s.cost) or "-"
    if base and s.name == CLAW then
        -- in brackets: Claw with all talent points for it
        local best = base * ns.TalentBonus(s.name, true)
        final = final .. string.format(" (%d)", best)
        per = per .. string.format(" (%.1f)", best / s.cost)
    end
    local crit, two = ns.CritChance(s.name), ns.TwoCpChance(s.name)
    return {
        dmg = label,
        final = final,
        per = per,
        crit = crit and string.format("%.1f%%", crit) or "-",
        two = two and string.format("%.1f%%", two) or "-",
    }
end

function CELLS.finisher(s)
    local label, total, avg = ns.FinisherDamage(s.id)
    local cells = { dmg = label, final = total and string.format("%d", total) or "-" }
    for n = 1, MAX_CP do
        -- "per combo point / per energy", e.g. "88.0/8.8"
        cells["cp" .. n] = avg[n]
            and string.format("%.1f/%.1f", avg[n] / n, avg[n] / s.cost) or "-"
    end
    return cells
end

-- Building from 0 cp until you have at least n: each use gives 1 cp, or 2
-- with chance p, never more than 5. Returns the expected number of builder
-- uses and the chance of ending on each cp count (a crit can end one higher).
local function BuildUp(n, p)
    local at, builds, ends = { [0] = 1 }, 0, {}
    while next(at) do
        local nextAt = {}
        for cp, q in pairs(at) do
            builds = builds + q
            for gain, chance in pairs({ [1] = 1 - p, [2] = p }) do
                if chance > 0 then
                    local c = math.min(cp + gain, MAX_CP)
                    local into = c >= n and ends or nextAt
                    into[c] = (into[c] or 0) + q * chance
                end
            end
        end
        at = nextAt
    end
    return builds, ends
end

-- Builder numbers for a cycle: damage (with talents), energy, 2 cp chance.
local function BuilderStats(b)
    local _, base = ns.Damage(b.id)
    if not base then return end
    return base * ns.TalentBonus(b.name), b.cost, (ns.TwoCpChance(b.name) or 0) / 100
end

-- Average damage multiplier from crits (a crit does double damage).
-- Only a direct hit can crit: bleeds like Rip ("damage over X sec") can't,
-- and for a builder like Rake only its first hit counts.
local function CritMult(skill, id)
    local crit = (ns.CritChance(skill) or 0) / 100
    if GROUP[skill] == "finisher" then
        if ns.SpellText(id):find("damage over %d+ sec") then return 1 end
        return 1 + crit
    end
    local _, total, direct = ns.Damage(id)
    if not total or total == 0 then return 1 + crit end
    return 1 + crit * (direct or total) / total
end

-- One finisher's cycle with a section's builder, for 1..5 cp:
-- { [n] = { dmg, critDmg, energy, builds } } (nil entries where the
-- finisher text has no number for that cp), or nil without the builder.
local function CycleNumbers(s, sec, byName)
    local b = byName[sec.builder]
    local bDmg, bCost, p
    if b then bDmg, bCost, p = BuilderStats(b) end
    if not bDmg then return end
    local _, _, avg = ns.FinisherDamage(s.id)
    local bCrit, fCrit = CritMult(b.name, b.id), CritMult(s.name, s.id)
    local out = {}
    for n = 1, MAX_CP do
        local builds, ends = BuildUp(n, p)
        local dmg, ok = builds * bDmg, true
        local critDmg = dmg * bCrit -- same cycle, crits counted
        for c, q in pairs(ends) do
            local f = avg[c] or avg[n]
            if not f then ok = false break end
            dmg = dmg + q * f
            critDmg = critDmg + q * f * fCrit
        end
        if ok then
            out[n] = { dmg = dmg, critDmg = critDmg, builds = builds,
                       energy = builds * bCost + s.cost }
        end
    end
    return out, b
end

function CELLS.cycle(s, sec, byName)
    local cells = { dmg = "-", final = "-", _cost = "-" }
    local nums, b = CycleNumbers(s, sec, byName)
    if not nums then return cells end
    for n = 1, MAX_CP do
        local c = nums[n]
        if c then
            -- damage per energy for the whole cycle (cp come from energy
            -- spent on builders, so energy is the only real cost);
            -- in brackets: the same with crits counted
            cells["cp" .. n] = string.format("%.2f (%.2f)", c.dmg / c.energy, c.critDmg / c.energy)
            if n == MAX_CP then
                cells.final = string.format("%d (%d)", c.dmg, c.critDmg)
                cells.dmg = string.format("%.1f x %s", c.builds, b.name)
                cells._cost = string.format("%d", c.energy)
            end
        else
            cells["cp" .. n] = "-"
        end
    end
    return cells
end

-- The window -------------------------------------------------------------
local win = CreateFrame("Frame", "DruidHelperCatSkills", UIParent, "BackdropTemplate")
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
title:SetText("Cat Form Energy Skills")

local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

local empty = win:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
empty:SetPoint("TOP", 0, -TOP - 8)
empty:SetText("No energy skills in your spellbook.")

-- Shows a section's columns on a header or row (making missing cells)
-- and hides cells that section doesn't use. Row cells are cleared.
local function SetColumns(frame, section, isHead)
    for _, fs in pairs(frame.cells) do fs:Hide() end
    local x = COST_W
    for _, col in ipairs(COLUMNS[section]) do
        local fs = frame.cells[col.key]
        if not fs then
            fs = frame:CreateFontString(nil, "OVERLAY",
                isHead and "GameFontDisableSmall" or col.font or "GameFontHighlight")
            fs:SetJustifyH("RIGHT")
            frame.cells[col.key] = fs
        end
        fs:ClearAllPoints()
        if isHead then
            fs:SetPoint("BOTTOMRIGHT", -x, 5)
            fs:SetText(col.head)
        else
            fs:SetPoint("RIGHT", -x, 0)
            fs:SetWidth(col.width)
            fs:SetText("")
        end
        fs:Show()
        x = x + col.width
    end
end

local heads = {}
local function GetHead(i)
    if heads[i] then return heads[i] end
    local h = CreateFrame("Frame", nil, win)
    h:SetSize(WIDTH - PAD * 2, HEAD_H)
    h.text = h:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h.text:SetPoint("BOTTOMLEFT", 0, 5)
    h.line = h:CreateTexture(nil, "ARTWORK")
    h.line:SetColorTexture(0.75, 0.6, 0.35, 0.8) -- same gold as the mana bar border
    h.line:SetHeight(1)
    h.line:SetPoint("BOTTOMLEFT", 0, 2)
    h.line:SetPoint("BOTTOMRIGHT", 0, 2)
    h.cost = h:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    h.cost:SetPoint("BOTTOMRIGHT", 0, 5)
    h.cost:SetText("Energy")
    h.cells = {}
    heads[i] = h
    return h
end

local rows = {}
local function GetRow(i)
    if rows[i] then return rows[i] end
    local r = CreateFrame("Frame", nil, win)
    r:SetSize(WIDTH - PAD * 2, ROW_H)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(20, 20)
    r.icon:SetPoint("LEFT")
    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
    r.cost = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    r.cost:SetPoint("RIGHT")
    r.cells = {}
    r:EnableMouse(true)
    r:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetSpellByID(self.spellID)
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", GameTooltip_Hide)
    rows[i] = r
    return r
end

local function PlaceAt(frame, y)
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", PAD, -y)
    frame:Show()
end

-- While an item is previewed: each number in a cell becomes its change,
-- e.g. "7.99 (8.45)" -> "+0.12 (+0.15)", green if better, red if worse,
-- grey 0 if unchanged. Cells with no change keep their text.
local NUM = "%-?%d+%.?%d*"
local function ShowChange(new, old, lowerIsBetter)
    if not old or new == old then return new end
    local olds = {}
    for y in old:gmatch(NUM) do olds[#olds + 1] = y end
    local i = 0
    local out = new:gsub(NUM, function(x)
        i = i + 1
        local y = olds[i] and tonumber(olds[i])
        if not y then return x end
        local dec = x:match("%.(%d+)")
        local d = string.format("%+." .. (dec and #dec or 0) .. "f", tonumber(x) - y)
        if tonumber(d) == 0 then return "|cff8080800|r" end
        local better = (tonumber(d) > 0) ~= (lowerIsBetter or false)
        return (better and "|cff40ff40" or "|cffff4040") .. d .. "|r"
    end)
    return out
end

local function FillRow(r, s, sec, byName)
    r.spellID = s.id
    r.icon:SetTexture(s.icon)
    r.name:SetText(s.name)
    r.cost:SetText(s.cost)
    SetColumns(r, sec.key, false)
    local cells = CELLS[sec.key]
    if cells then
        local now = cells(s, sec, byName)
        local base -- the same cells without the previewed item
        if ns.preview then
            local p = ns.preview
            ns.preview = nil
            base = cells(s, sec, byName)
            ns.preview = p
        end
        for key, text in pairs(now) do
            -- energy and builds: lower is better
            text = ShowChange(text, base and base[key], key == "_cost" or key == "dmg")
            if key == "_cost" then
                r.cost:SetText(text) -- a section can show its own energy
            else
                r.cells[key]:SetText(text)
            end
        end
    end
end

-- Builds the whole table; returns the skills shown.
local function Fill()
    local list = CollectCatSkills()
    local groups, byName = {}, {}
    for _, s in ipairs(list) do
        local key = GROUP[s.name] or "other"
        groups[key] = groups[key] or {}
        table.insert(groups[key], s)
        byName[s.name] = s
    end

    local y, nRow, nHead = TOP, 0, 0
    for _, sec in ipairs(SECTIONS) do
        local skills = groups[sec.from or sec.key]
        -- a cycle section needs its builder in the spellbook
        if sec.builder and not byName[sec.builder] then skills = nil end
        if skills then
            if nHead > 0 then y = y + 6 end -- breathing room above the next section
            nHead = nHead + 1
            local h = GetHead(nHead)
            h.text:SetText(sec.label)
            SetColumns(h, sec.key, true)
            PlaceAt(h, y)
            y = y + HEAD_H + 2
            for _, s in ipairs(skills) do
                nRow = nRow + 1
                local r = GetRow(nRow)
                FillRow(r, s, sec, byName)
                PlaceAt(r, y)
                y = y + ROW_H
            end
        end
    end
    for i = nRow + 1, #rows do rows[i]:Hide() end
    for i = nHead + 1, #heads do heads[i]:Hide() end
    empty:SetShown(#list == 0)
    win:SetHeight((#list == 0 and TOP + ROW_H or y) + PAD + 4)
    return list
end

-- Many refresh requests in a row (spell data arriving, damage changing)
-- become one Fill on the next frame.
local pending = false
local function RequestFill()
    if not (C_Timer and C_Timer.After) then
        if win:IsShown() then Fill() end
        return
    end
    if pending then return end
    pending = true
    C_Timer.After(0, function()
        pending = false
        if win:IsShown() then Fill() end
    end)
end

-- Spell text can arrive a moment after we ask; ask the game to load the
-- spells that aren't loaded yet and fill the table again once they are.
local function Show()
    ns.ResetTalents() -- read talents fresh each time the window opens
    local list = Fill()
    if not (Spell and Spell.CreateFromSpellID) then return end
    for _, s in ipairs(list) do
        local spell = Spell:CreateFromSpellID(s.id)
        if not (spell.IsSpellDataCached and spell:IsSpellDataCached()) then
            spell:ContinueOnSpellLoad(RequestFill)
        end
    end
end
win:SetScript("OnShow", Show)

-- weapon damage changes with form and gear, so refresh while open
win:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
win:RegisterUnitEvent("UNIT_DAMAGE", "player")
-- crit chance changes with gear, agility and buffs (e.g. Leader of the Pack)
pcall(win.RegisterEvent, win, "PLAYER_EQUIPMENT_CHANGED")
pcall(win.RegisterEvent, win, "COMBAT_RATING_UPDATE")
win:RegisterUnitEvent("UNIT_STATS", "player")
win:RegisterUnitEvent("UNIT_AURA", "player")
-- talents learned, reset or switched (DruidHelper_Talents.lua resets its
-- cache on these; unknown event names are skipped)
for _, e in ipairs({ "SPELLS_CHANGED", "CHARACTER_POINTS_CHANGED", "TRAIT_CONFIG_UPDATED",
        "ACTIVE_PLAYER_SPECIALIZATION_CHANGED", "PLAYER_TALENT_UPDATE" }) do
    pcall(win.RegisterEvent, win, e)
end

win:SetScript("OnEvent", function(self)
    if self:IsShown() then RequestFill() end
end)

-- For the item preview (DruidHelper_ItemPreview.lua) -----------------------
ns.CatSkillsRefresh = RequestFill

-- Every builder + finisher cycle at 5 cp, as the cycle tables show it:
-- { { label = "Shred + Rip", plain = dmg/energy, crit = with crits }, ... }
function ns.CycleSummary()
    local finishers, byName = {}, {}
    for _, s in ipairs(CollectCatSkills()) do
        byName[s.name] = s
        if GROUP[s.name] == "finisher" then finishers[#finishers + 1] = s end
    end
    local out = {}
    for _, sec in ipairs(SECTIONS) do
        if sec.builder then
            for _, s in ipairs(finishers) do
                local nums = CycleNumbers(s, sec, byName)
                local c = nums and nums[MAX_CP]
                if c then
                    out[#out + 1] = { label = sec.builder .. " + " .. s.name,
                        plain = c.dmg / c.energy, crit = c.critDmg / c.energy }
                end
            end
        end
    end
    return out
end

SLASH_CATSKILLS1 = "/catskills"
SlashCmdList.CATSKILLS = function()
    win:SetShown(not win:IsShown())
end
