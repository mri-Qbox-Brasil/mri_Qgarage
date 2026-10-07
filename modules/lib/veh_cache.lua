--- In-memory client cache for vehicle properties (mods/deformation/health/fuel).
--- Purpose: avoid re-fetching the same vehicle props from the server twice
--- (once on preview, once again on spawn) within a single garage session.

---@class VehCache : OxClass
---@field private store table<string, table>
local VehCache = lib.class('VehCache')

function VehCache:constructor()
    self.store = {}
end

--- Store props for a plate.
---@param plate string
---@param data table
---@return boolean?
function VehCache:set(plate, data)
    if not plate or not data then return end
    self.store[plate] = data
    return true
end

--- Get cached props for a plate (nil if not cached).
---@param plate string
---@return table?
function VehCache:get(plate)
    if not plate then return nil end
    return self.store[plate]
end

--- Drop a single plate from the cache.
---@param plate string
function VehCache:remove(plate)
    if plate then
        self.store[plate] = nil
    end
end

--- Wipe the whole cache (call when the garage UI closes).
function VehCache:clear()
    self.store = {}
end

return VehCache:new()
