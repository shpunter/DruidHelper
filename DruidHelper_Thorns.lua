-- Druid Helper: a Thorns icon left of the player frame's portrait, level
-- with the health and mana bars, shown while you know Thorns and the buff
-- is missing or has less than 2 minutes left (with a cooldown swipe and
-- the seconds remaining).

local _, class = UnitClass("player")
if class ~= "DRUID" then return end

-- Thorns, every rank (Classic spell IDs).
local THORNS = { 467, 782, 1075, 8914, 9756, 9910 }
local WARN = 120 -- seconds left before the icon shows up

local health = PlayerFrame and (PlayerFrame.healthbar or PlayerFrameHealthBar)
if not health then return end
local power = PlayerFrame.manabar or PlayerFrameManaBar
local portrait = PlayerPortrait or PlayerFrame.portrait
local GAP = 16 -- room between the icon and the portrait's gold ring

local texture = (C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(467))
    or (GetSpellTexture and GetSpellTexture(467))
    or "Interface\\Icons\\Spell_Nature_Thorns"

local icon = CreateFrame("Frame", "DruidHelperThornsIcon", PlayerFrame)
icon:SetFrameLevel(PlayerFrame:GetFrameLevel() + 6)
icon:SetSize(22, 22)
icon:Hide()

local function Place(dx)
    icon:ClearAllPoints()
    icon:SetPoint("TOPRIGHT", health, "TOPLEFT", -dx, 0)
end
Place(80) -- rough default until the first measure

local tex = icon:CreateTexture(nil, "ARTWORK")
tex:SetAllPoints()
tex:SetTexture(texture)
tex:SetTexCoord(0.07, 0.93, 0.07, 0.93) -- trim the default icon border

-- Cooldown swipe over the icon; our own text shows the seconds instead
-- of the game's countdown numbers.
local cd = CreateFrame("Cooldown", nil, icon, "CooldownFrameTemplate")
cd:SetAllPoints(tex)
cd:SetDrawEdge(false)
if cd.SetHideCountdownNumbers then cd:SetHideCountdownNumbers(true) end

-- Red rounded border (about 6 px corner radius). Frames can't round
-- corners themselves, so use the tooltip edge art, whose corners are
-- rounded, and inset the icon so its square corners stay under the edge.
local border = CreateFrame("Frame", nil, icon, BackdropTemplateMixin and "BackdropTemplate")
border:SetPoint("TOPLEFT", -2, 2)
border:SetPoint("BOTTOMRIGHT", 2, -2)
border:SetFrameLevel(cd:GetFrameLevel() + 1)
border:SetBackdrop({
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    edgeSize = 12,
})
border:SetBackdropBorderColor(1, 0.1, 0.1, 1)
-- The backdrop's own resize handler does maths on the frame's width, which
-- is hidden ("secret") in combat because the icon hangs off the player
-- frame: that raised a Lua error. Use a safe handler instead; Fit() redoes
-- the border art after combat.
local function FixBorder()
    pcall(border.SetupTextureCoordinates, border)
end
border:SetScript("OnSizeChanged", FixBorder)
tex:ClearAllPoints()
tex:SetPoint("TOPLEFT", 1, -1)
tex:SetPoint("BOTTOMRIGHT", -1, 1)

local overlay = CreateFrame("Frame", nil, icon)
overlay:SetAllPoints()
overlay:SetFrameLevel(border:GetFrameLevel() + 1)
local timer = overlay:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
timer:SetPoint("CENTER", 0, 0)
-- Bold red seconds: same font, a bit bigger, with a thick outline.
do
    local file, size = timer:GetFont()
    timer:SetFont(file, (size or 12) + 2, "THICKOUTLINE")
end
timer:SetTextColor(1, 0.1, 0.1)

-- Fit the icon to the health + mana bars' height. Sizes are hidden
-- ("secret") in combat, so only measure outside it and keep the last fit.
local function Fit()
    local top, bottom = health:GetTop(), (power or health):GetBottom()
    local h = top - bottom
    -- all maths first, so a hidden value fails before anything changes
    local dx = health:GetLeft() - (portrait or health):GetLeft() + GAP
    if h > 8 then icon:SetSize(h, h) end
    if portrait then Place(dx) end
end

local function KnowsThorns()
    for _, id in ipairs(THORNS) do
        if IsPlayerSpell(id) then return true end
    end
    return false
end

local THORNS_NAME = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(467))
    or (GetSpellInfo and GetSpellInfo(467)) or "Thorns"

local function IsThorns(id, name)
    local ok, hit = pcall(function()
        for _, t in ipairs(THORNS) do
            if id == t then return true end
        end
        return name == THORNS_NAME
    end)
    return ok and hit
end

-- A buff cast by someone else may carry hidden ("secret") timer values:
-- comparing them raises an error. Return plain numbers, or 0, 0 (present,
-- time unknown) when they can't be used.
local function Timer(exp, dur)
    local ok = pcall(function() return (exp or 0) > 0 and (dur or 0) >= 0 end)
    if ok then return exp or 0, dur or 0 end
    return 0, 0
end

-- Returns the buff's expiration time (0 = never expires or unknown) and
-- duration, or nil if missing. Counts Thorns from any caster.
local function ReadThorns()
    if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
        for _, id in ipairs(THORNS) do
            local aura = C_UnitAuras.GetPlayerAuraBySpellID(id)
            if aura then return Timer(aura.expirationTime, aura.duration) end
        end
    end
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        for i = 1, 40 do
            local aura = C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")
            if not aura then break end
            if IsThorns(aura.spellId, aura.name) then
                return Timer(aura.expirationTime, aura.duration)
            end
        end
    elseif UnitBuff then
        for i = 1, 40 do
            local name, _, _, _, dur, exp, _, _, _, id = UnitBuff("player", i)
            if not name then break end
            if IsThorns(id, name) then return Timer(exp, dur) end
        end
    end
    return nil
end

local known, expires, duration = false, nil, 0

-- Aura data may be hidden ("secret") in combat on this client: if the
-- read is refused, keep the last expiration time we saw.
local function Scan()
    known = KnowsThorns() and not UnitIsDeadOrGhost("player")
    local ok, exp, dur = pcall(ReadThorns)
    if not ok then return end
    expires, duration = exp, dur or 0
    if expires and expires > 0 and duration > 0 then
        cd:SetCooldown(expires - duration, duration)
    else
        cd:SetCooldown(0, 0)
    end
end

local function Update()
    if not known then icon:Hide() return end
    if not expires then
        timer:SetText("")
        icon:Show()
        return
    end
    local left = expires > 0 and expires - GetTime() or math.huge
    if left >= WARN then icon:Hide() return end
    if left <= 0 then
        timer:SetText("")
    else
        timer:SetFormattedText("%d", math.ceil(left))
    end
    icon:Show()
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("SPELLS_CHANGED")      -- learned Thorns
events:RegisterEvent("PLAYER_DEAD")
events:RegisterEvent("PLAYER_ALIVE")
events:RegisterEvent("PLAYER_UNGHOST")
events:RegisterEvent("PLAYER_REGEN_ENABLED") -- re-check after combat
events:RegisterUnitEvent("UNIT_AURA", "player")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_REGEN_ENABLED" then
        pcall(Fit)
        FixBorder()
    end
    Scan()
    Update()
end)

-- The 2-minute mark passes without any event, so tick the countdown.
local elapsed = 0
events:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < 0.5 then return end
    elapsed = 0
    Update()
end)
