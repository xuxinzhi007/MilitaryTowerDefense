if isServer() then return end

-- Shared world-overlay helpers for emplacement UI (ammo labels, status panel,
-- claymore range). Engine still draws IsoThumpable sprites from the pack;
-- this file only covers the floating Lua overlays.

require "MilitaryTowerDefense/MTD_Defs"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense
MTD.Client = MTD.Client or {}

-- IsoThumpable with md.MTD on a square. Optional typeKey filter.
function MTD.Client.findIsoOnSquare(sq, typeKey)
    if not sq then return nil end
    local objs = sq:getSpecialObjects()
    if not objs then return nil end
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        if o and instanceof(o, "IsoThumpable") then
            if o.hasModData and o:hasModData() then
                local md = o:getModData()
                if md and md.MTD and md.MTD.type then
                    if (not typeKey) or md.MTD.type == typeKey then
                        return o, md.MTD
                    end
                end
            end
        end
    end
    return nil
end

-- isoToScreenX returns only X; Y must come from isoToScreenY.
function MTD.Client.worldToScreen(x, y, z)
    if not isoToScreenX or not isoToScreenY then return nil, nil end
    local sx = isoToScreenX(0, x, y, z or 0)
    local sy = isoToScreenY(0, x, y, z or 0)
    if type(sx) ~= "number" or type(sy) ~= "number" then return nil, nil end
    if sx ~= sx or sy ~= sy then return nil, nil end
    return sx, sy
end

print("[MilitaryTowerDefense] MTD_WorldDraw loaded (0.1.32 shared overlays)")
