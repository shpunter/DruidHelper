-- Druid Helper: a mana bar under the player frame's rage/energy bar,
-- shown only while a druid is shapeshifted into a non-mana form.
-- The blue fill is an exact copy of the energy fill's size, placed one
-- "bar step" lower (the same distance the energy bar sits below health).

local _, class = UnitClass("player")
if class ~= "DRUID" then return end

local MANA = (Enum and Enum.PowerType and Enum.PowerType.Mana) or 0
local EDGE = 9    -- size of the rounded border pieces (thin, rounded corners)
local BORDER = 3  -- how far the blue fill sits inside the border
local SHADOW = 3  -- inner shadow depth in pixels

-- Find the player frame's power bar (old and new Blizzard layouts).
local function FindPowerBar()
    if PlayerFrame and PlayerFrame.manabar then return PlayerFrame.manabar end
    if PlayerFrameManaBar then return PlayerFrameManaBar end
    local c = PlayerFrame and PlayerFrame.PlayerFrameContent
    local m = c and c.PlayerFrameContentMain
    local area = m and m.ManaBarArea
    return area and area.ManaBar
end

-- No power bar found: the mana bar stays hidden (see Refresh).
local energy = FindPowerBar()
local health = PlayerFrame.healthbar or PlayerFrameHealthBar

-- Gold rounded frame: exactly the energy bar's size.
local box = CreateFrame("Frame", "DruidHelperFrame", PlayerFrame, "BackdropTemplate")
box:SetFrameLevel(PlayerFrame:GetFrameLevel() + 5)
box:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", -- rounded corners
    edgeSize = EDGE,
    insets = { left = BORDER, right = BORDER, top = BORDER, bottom = BORDER },
})
box:SetBackdropColor(0.12, 0.08, 0.05, 0.9)
box:SetBackdropBorderColor(0.75, 0.6, 0.35, 1)
-- The backdrop's own resize handler does maths on the width, which is hidden
-- ("secret") in combat for frames on the player frame: guard it.
box:SetScript("OnSizeChanged", function(self)
    pcall(self.SetupTextureCoordinates, self)
end)

-- The blue fill, inset inside the frame.
local bar = CreateFrame("StatusBar", "DruidHelperBar", box)
bar:SetPoint("TOPLEFT", BORDER, -BORDER)
bar:SetPoint("BOTTOMRIGHT", -BORDER, BORDER)
bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
local c = PowerBarColor and PowerBarColor["MANA"]
bar:SetStatusBarColor(c and c.r or 0, c and c.g or 0, c and c.b or 1)

-- Inner shadow: dark edges fading toward the middle of the fill.
local DARK, CLEAR = CreateColor(0, 0, 0, 0.7), CreateColor(0, 0, 0, 0)
local function Shade(p1, p2, w, h, dir, from, to)
    local t = bar:CreateTexture(nil, "ARTWORK", nil, 7)
    t:SetTexture("Interface\\Buttons\\WHITE8X8")
    t:SetPoint(p1)
    t:SetPoint(p2)
    if w then t:SetWidth(w) else t:SetHeight(h) end
    t:SetGradient(dir, from, to)
end
Shade("TOPLEFT", "TOPRIGHT", nil, SHADOW, "VERTICAL", CLEAR, DARK)       -- top
Shade("BOTTOMLEFT", "BOTTOMRIGHT", nil, SHADOW - 1, "VERTICAL", DARK, CLEAR) -- bottom
Shade("TOPLEFT", "BOTTOMLEFT", SHADOW, nil, "HORIZONTAL", DARK, CLEAR)   -- left
Shade("TOPRIGHT", "BOTTOMRIGHT", SHADOW, nil, "HORIZONTAL", CLEAR, DARK) -- right

local text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
text:SetPoint("CENTER", 0, 0)

-- Copy the energy bar's size; leave the same gap as health -> energy.
-- Positions are hidden ("secret") in combat, so we only measure outside
-- combat and keep the last good layout; a failed measure changes nothing.
local function Measure()
    local w, h = energy:GetSize()
    local gap = 2
    if health and health.GetBottom and health:GetBottom() and energy:GetTop() then
        gap = health:GetBottom() - energy:GetTop()
    end
    -- all maths first, so a hidden value fails before anything is moved
    local bw, bh, y = w + 1, h + 3, -gap - 2 -- a bit bigger to match the energy frame
    box:ClearAllPoints()
    box:SetSize(bw, bh)
    box:SetPoint("TOPLEFT", energy, "BOTTOMLEFT", 0, y)
end

-- Measure only when the layout may have changed ("dirty"), not on every
-- power tick. In combat, keep the last good layout if there is one.
local placed, dirty = false, true
local function Place()
    if not dirty then return end
    if placed and InCombatLockdown() then return end
    if pcall(Measure) then placed, dirty = true, false end
end
if energy then
    energy:HookScript("OnSizeChanged", function() dirty = true end)
end

local LAYOUT_EVENTS = {
    PLAYER_ENTERING_WORLD = true, UPDATE_SHAPESHIFT_FORM = true,
    UNIT_DISPLAYPOWER = true, PLAYER_REGEN_ENABLED = true,
}

-- Values may be hidden ("secret") in combat on this client, so every
-- call that touches them is protected and simply skipped if refused.
local function Refresh(_, event)
    if LAYOUT_EVENTS[event] then dirty = true end
    if not energy or UnitPowerType("player") == MANA then
        box:Hide()
        return
    end
    Place()
    box:Show()
    local cur, max = UnitPower("player", MANA), UnitPowerMax("player", MANA)
    pcall(bar.SetMinMaxValues, bar, 0, max)
    pcall(bar.SetValue, bar, cur)
    pcall(text.SetFormattedText, text, "%d / %d", cur, max)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
events:RegisterEvent("PLAYER_REGEN_ENABLED") -- re-measure after combat
events:RegisterUnitEvent("UNIT_DISPLAYPOWER", "player")
events:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player")
events:RegisterUnitEvent("UNIT_MAXPOWER", "player")
events:SetScript("OnEvent", Refresh)
