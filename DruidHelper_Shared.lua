-- Small helpers used by several Druid Helper files: reading numbers the
-- game may hide, your threat on the target, an item's equip slot, and the
-- movable window of /catskills and /bearthreat. Shared via ns.

local _, ns = ...
local _, class = UnitClass("player")
if class ~= "DRUID" then return end

-- The value, or nil if the game hides it from addons ("secret").
function ns.Plain(v)
    if v == nil or (issecretvalue and issecretvalue(v)) then return nil end
    return v
end

-- Same, but nil for anything that isn't a number too.
local function PlainNumber(v)
    if type(v) ~= "number" or (issecretvalue and issecretvalue(v)) then return nil end
    return v
end
ns.PlainNumber = PlainNumber

-- Your exact threat on your target; nil without a target or if hidden.
function ns.ReadThreat()
    if not UnitExists("target") then return end
    local ok, _, _, _, _, value = pcall(UnitDetailedThreatSituation, "player", "target")
    if ok then return PlainNumber(value) end
end

-- The item's equip slot ("INVTYPE_HEAD", "" if none) and class ID.
function ns.EquipLoc(link)
    local get = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if not get then return end
    local ok, _, _, _, loc, _, classID = pcall(get, link)
    if ok then return loc, classID end
end

-- A hidden, movable window with a title and a close button, in the middle
-- of the screen. `name` is its global name, which Escape needs to close it.
function ns.CreateWindow(name, width, height, titleText)
    local win = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
    win:SetSize(width, height)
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
    title:SetText(titleText)

    local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -6, -6)
    return win
end
