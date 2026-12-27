-- Side-by-side pairs for rings and trinkets, which can go in two slots.
-- One row per choice: [the equipped item] [the hovered item + the change
-- from swapping it in]. The game's own "Equipped" tooltips are hidden
-- meanwhile, since the rows already show them.
-- DruidHelper_ItemPreview.lua works out the changes and shows the pairs.

local _, ns = ...
local _, class = UnitClass("player")
if class ~= "DRUID" then return end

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

function ns.HidePairs()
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
ns.AddIcon = AddIcon

local function LinkIcon(link)
    local get = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
    local ok, tex = pcall(get, link)
    return ok and tex or nil
end
ns.LinkIcon = LinkIcon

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

-- `list` has the two choices, the best first (it is already on
-- GameTooltip); addLines(tip, choice, best) writes a choice's changes.
function ns.ShowPairs(link, list, addLines)
    pairsShown = true
    ShowEquipped(PairTip(1), list[1].slots[1])
    ShowEquipped(PairTip(2), list[2].slots[1])
    local new2 = PairTip(3)
    new2:SetOwner(UIParent, "ANCHOR_NONE")
    new2:SetHyperlink(link)
    AddIcon(new2, LinkIcon(link))
    addLines(new2, list[2], false)
    new2:Show()
    Layout()
    -- GameTooltip's final height is known only once it has been drawn
    if C_Timer and C_Timer.After then C_Timer.After(0, Layout) end
    for _, t in ipairs(SHOPPING) do t:Hide() end
end
