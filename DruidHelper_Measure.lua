-- /druidmana: measures the player frame's bars and their border pieces
-- and saves the numbers to DruidHelperDump (written to disk on /reload),
-- so the mana bar can copy the game's own look exactly.

local _, ns = ...

local function Rect(obj)
    local l, b, w, h = obj:GetRect()
    if not l then return "no-rect" end
    return string.format("L%.1f B%.1f W%.1f H%.1f", l, b, w, h)
end

local function Describe(obj)
    local parts = {
        obj:GetObjectType(),
        obj:GetName() or (obj.GetDebugName and obj:GetDebugName()) or "?",
        Rect(obj),
        obj:IsShown() and "shown" or "hidden",
    }
    if obj.GetAtlas and obj:GetAtlas() then
        parts[#parts + 1] = "atlas=" .. tostring(obj:GetAtlas())
    end
    if obj.GetTexture and obj:GetTexture() then
        parts[#parts + 1] = "tex=" .. tostring(obj:GetTexture())
    end
    if obj.GetDrawLayer then
        parts[#parts + 1] = "layer=" .. tostring(obj:GetDrawLayer())
    end
    if obj.GetTexCoord then
        parts[#parts + 1] = "coord=" .. table.concat({ obj:GetTexCoord() }, ",")
    end
    if obj.GetVertexColor then
        local r, g, b = obj:GetVertexColor()
        parts[#parts + 1] = string.format("color=%.2f,%.2f,%.2f", r or 0, g or 0, b or 0)
    end
    return table.concat(parts, " | ")
end

-- Everything inside a frame: its own regions plus child frames, nested.
local function Walk(frame, depth, out)
    out[#out + 1] = string.rep("  ", depth) .. Describe(frame)
    if depth > 4 then return end
    for _, r in ipairs({ frame:GetRegions() }) do
        out[#out + 1] = string.rep("  ", depth + 1) .. Describe(r)
    end
    for _, child in ipairs({ frame:GetChildren() }) do
        Walk(child, depth + 1, out)
    end
end

SLASH_DRUIDMANA1 = "/druidmana"
SlashCmdList.DRUIDMANA = function()
    local out = {}
    local a = ns.anchor
    out[#out + 1] = "anchor: " .. (a and Describe(a) or "none")
    out[#out + 1] = "scale: " .. tostring(PlayerFrame:GetEffectiveScale())
    Walk(PlayerFrame, 0, out)
    DruidHelperDump = out
    print("Druid Helper: measured " .. #out .. " pieces. Now type /reload so it is saved.")
end
