-- Druid Helper: a swing timer under the mana bar, in Bear Form.
--
-- This client gives addons no combat log and no UNIT_COMBAT, so a swing
-- is spotted from two things we can read, changing together:
--   * your threat on your target goes up, and
--   * your Rage goes up,
-- with no spell cast at that moment. (A Lacerate tick gives threat but no
-- Rage; being hit gives Rage but no threat.) Maul replaces a swing, so its
-- cast counts as one. A miss or dodge gives neither, so after each swing
-- the bar keeps cycling at your attack speed until the next one is seen.

local _, ns = ...
local _, class = UnitClass("player")
if class ~= "DRUID" then return end

local box = DruidHelperFrame -- the mana bar's frame (DruidHelper.lua)
if not box then return end

local RAGE = (Enum and Enum.PowerType and Enum.PowerType.Rage) or 1
local TOGETHER = 0.3 -- threat and Rage within this many seconds = one swing
local CAST_GAP = 0.4 -- ignore changes this soon after a (non-Maul) cast

local MAUL = ns.SpellName and ns.SpellName(6807) or "Maul"

local function Plain(v) -- nil for numbers the game hides from addons
    if type(v) ~= "number" or (issecretvalue and issecretvalue(v)) then return nil end
    return v
end

local function InBear()
    if not GetShapeshiftFormID then return false end
    local f = GetShapeshiftFormID()
    return f == (BEAR_FORM or 5) or f == 8 -- 8: Dire Bear on some clients
end

-- The bar ------------------------------------------------------------------
local frame = CreateFrame("Frame", "DruidHelperSwing", box, "BackdropTemplate")
frame:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, 1)
frame:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", 0, 1)
frame:SetHeight(11)
frame:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    edgeSize = 8,
    insets = { left = 2, right = 2, top = 2, bottom = 2 },
})
frame:SetBackdropColor(0.12, 0.08, 0.05, 0.9)
frame:SetBackdropBorderColor(0.75, 0.6, 0.35, 1)
frame:SetScript("OnSizeChanged", function(self) -- width may be secret in combat
    pcall(self.SetupTextureCoordinates, self)
end)
frame:Hide()

local bar = CreateFrame("StatusBar", nil, frame)
bar:SetPoint("TOPLEFT", 2, -2)
bar:SetPoint("BOTTOMRIGHT", -2, 2)
bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
bar:SetMinMaxValues(0, 1)

local text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
text:SetPoint("CENTER", 0, 0)
text:SetFont(text:GetFont(), 9, "OUTLINE")

local SEEN = { 1, 0.6, 0.1 }    -- orange: timed from a swing we saw
local GUESS = { 0.6, 0.5, 0.4 } -- grey: no swing seen, guessing on speed

-- Swing detection ------------------------------------------------------------
local speed = 2.5
local lastSwing, guessed -- time of the swing the bar counts from
local threatUp, rageUp, castAt = 0, 0, 0
local lastThreat, lastRage
local targetChanged -- the target's GUID is secret in combat: use the event

local function ReadSpeed()
    local ok, s = pcall(UnitAttackSpeed, "player")
    s = ok and Plain(s)
    if s and s > 0 then speed = s end
end

local function Swing(at)
    lastSwing, guessed = at, false
    threatUp, rageUp = 0, 0 -- used up
end

local function Check()
    if threatUp > 0 and rageUp > 0 and math.abs(threatUp - rageUp) <= TOGETHER
            and math.min(threatUp, rageUp) - castAt > CAST_GAP then
        Swing(math.min(threatUp, rageUp))
    end
end

local function ReadThreat()
    if not UnitExists("target") then return end
    local ok, _, _, _, _, value = pcall(UnitDetailedThreatSituation, "player", "target")
    if ok then return Plain(value) end
end

local function OnUpdate()
    local now = GetTime()
    -- threat, read every frame (there is no event that carries it)
    local value = ReadThreat()
    if targetChanged then
        targetChanged, lastThreat = false, value
    elseif value then
        if lastThreat and value > lastThreat then threatUp = now; Check() end
        lastThreat = value
    end
    -- the bar
    if not lastSwing then
        bar:SetValue(0)
        text:SetText("")
        return
    end
    local since = now - lastSwing
    if since > speed then -- next swing not seen (missed, dodged): keep going
        lastSwing, guessed = lastSwing + speed * math.floor(since / speed), true
        since = now - lastSwing
    end
    local c = guessed and GUESS or SEEN
    bar:SetStatusBarColor(c[1], c[2], c[3])
    bar:SetValue(since / speed)
    text:SetFormattedText("%.1f", speed - since)
end

local function Update()
    local show = InBear() and box:IsShown() and UnitAffectingCombat("player")
    frame:SetShown(show and true or false)
    frame:SetScript("OnUpdate", show and OnUpdate or nil)
    if not show then lastSwing, lastThreat = nil, nil end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_TARGET_CHANGED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player")
events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
events:RegisterUnitEvent("UNIT_ATTACK_SPEED", "player")
events:SetScript("OnEvent", function(_, event, _, arg2, arg3)
    if event == "UNIT_POWER_FREQUENT" then
        if arg2 ~= "RAGE" then return end
        local ok, rage = pcall(UnitPower, "player", RAGE)
        rage = ok and Plain(rage)
        if rage and lastRage and rage > lastRage then rageUp = GetTime(); Check() end
        lastRage = rage
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        local id = Plain(arg3)
        local name = id and ns.SpellName and ns.SpellName(id)
        if name == MAUL then Swing(GetTime()) else castAt = GetTime() end
    elseif event == "PLAYER_TARGET_CHANGED" then
        targetChanged = true
    elseif event == "UNIT_ATTACK_SPEED" then
        ReadSpeed()
    else
        ReadSpeed()
        Update()
    end
end)
