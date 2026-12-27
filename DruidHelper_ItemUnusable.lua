-- Red marks on items you can't use: the tooltip background, loot roll
-- frames and item button borders (bags, bank, merchant, loot...).
--
-- The game paints what stops you from using an item red in its tooltip;
-- that is read from the hidden scan tooltip (DruidHelper_Spells.lua).
-- DruidHelper_ItemPreview.lua, which handles hovering, tints the tooltip.

local _, ns = ...
local _, class = UnitClass("player")
if class ~= "DRUID" then return end

-- from the files loaded before this one
local EquipLoc = ns.EquipLoc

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
ns.ScannedUnusable = ScannedUnusable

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
ns.Unusable = Unusable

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
ns.TintTooltip = Tint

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

-- A skill learned (weapon, armor, profession): the answers may have changed.
local watcher = CreateFrame("Frame")
pcall(watcher.RegisterEvent, watcher, "SKILL_LINES_CHANGED")
watcher:SetScript("OnEvent", function() unusable = {} end)
