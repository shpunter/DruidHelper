-- Druid Helper: a soft red glow over the player frame's portrait
-- while you know Thorns but don't have it on yourself.

local _, class = UnitClass("player")
if class ~= "DRUID" then return end

-- Thorns, every rank (Classic spell IDs).
local THORNS = { 467, 782, 1075, 8914, 9756, 9910 }

local COLOR = { 0.6, 0.1, 0.05, 0.6 } -- reddish (r, g, b, strength)

local portrait = PlayerPortrait or (PlayerFrame and PlayerFrame.portrait)
if not portrait then return end

-- A round red disc on top of the portrait, in the portrait's own layer
-- so the frame's gold ring still draws over it. "ADD" blending only
-- brightens: the black backdrop turns red, the face stays readable.
local layer = portrait:GetDrawLayer()
local bg = portrait:GetParent():CreateTexture(nil, layer, nil, 7)
bg:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask")
bg:SetBlendMode("ADD")
bg:SetVertexColor(COLOR[1], COLOR[2], COLOR[3], COLOR[4])
bg:SetAllPoints(portrait)
bg:Hide()

local function KnowsThorns()
    for _, id in ipairs(THORNS) do
        if IsPlayerSpell(id) then return true end
    end
    return false
end

local function HasThorns()
    if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
        for _, id in ipairs(THORNS) do
            if C_UnitAuras.GetPlayerAuraBySpellID(id) then return true end
        end
        return false
    end
    for i = 1, 40 do
        local _, _, _, _, _, _, _, _, _, id = UnitBuff("player", i)
        if not id then return false end
        for _, t in ipairs(THORNS) do
            if id == t then return true end
        end
    end
    return false
end

-- Aura data may be hidden ("secret") in combat on this client: if the
-- check is refused, keep showing whatever we showed last.
local function Refresh()
    if not KnowsThorns() or UnitIsDeadOrGhost("player") then
        bg:Hide()
        return
    end
    local ok, has = pcall(HasThorns)
    if not ok then return end
    bg:SetShown(not has)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("SPELLS_CHANGED")      -- learned Thorns
events:RegisterEvent("PLAYER_DEAD")
events:RegisterEvent("PLAYER_ALIVE")
events:RegisterEvent("PLAYER_UNGHOST")
events:RegisterEvent("PLAYER_REGEN_ENABLED") -- re-check after combat
events:RegisterUnitEvent("UNIT_AURA", "player")
events:SetScript("OnEvent", Refresh)
